import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../models/sheet_models.dart';
import '../services/auth_service.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';
import 'categories_screen.dart';
import 'collaborators_screen.dart';
import 'sheet_actions.dart';

/// Opens details with its own [SheetController] (used from the home list).
void openSheetDetails(BuildContext context, SheetSummary s) {
  final home = context.read<HomeController>();
  final user = context.read<AuthService>().user!;
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: home),
        ChangeNotifierProvider(
          create: (_) => SheetController(backend: home.backend, initial: s, user: user),
        ),
      ],
      child: SheetDetailsScreen(sheet: s),
    ),
  ));
}

class SheetDetailsScreen extends StatelessWidget {
  const SheetDetailsScreen({super.key, required this.sheet});
  final SheetSummary sheet;

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SheetController>();
    final home = context.read<HomeController>();
    final s = sc.summary;
    final money = Money(sc.meta.currency);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final total = sc.expenses.fold<double>(0, (a, e) => a + e.amount);
    final months = sc.expenses.map((e) => e.monthKey).toSet().length;
    final dates = sc.expenses.map((e) => e.date).toList()..sort();

    void backHome() => Navigator.of(context).popUntil((r) => r.isFirst);

    return Scaffold(
      appBar: AppBar(title: const Text('Spreadsheet details')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(s.name, style: t.headlineSmall)),
                  if (sc.canEdit)
                    IconButton(
                      tooltip: 'Rename',
                      icon: const Icon(Icons.edit_rounded),
                      onPressed: () async {
                        final name = await promptText(context,
                            title: 'Rename spreadsheet', initial: s.name);
                        if (name == null || name.isEmpty || !context.mounted) return;
                        await withProgress(context, () async {
                          await sc.rename(name);
                          home.updateLocal(sc.summary);
                        });
                      },
                    ),
                ]),
                const SizedBox(height: 8),
                Row(children: [
                  RoleChip(s.role),
                  const SizedBox(width: 8),
                  Text('Your access', style: t.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          if (sc.loading && !sc.loaded)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            Card(
              child: Column(children: [
                _info(context, Icons.person_rounded, 'Owner',
                    s.ownerEmail.isNotEmpty ? s.ownerEmail : (s.isOwner ? 'You' : '—')),
                _info(context, Icons.receipt_long_rounded, 'Expenses',
                    '${sc.expenses.length} · ${money.format(total)}'),
                _info(context, Icons.calendar_view_month_rounded, 'Monthly sections',
                    months == 0 ? 'None yet' : '$months month${months == 1 ? '' : 's'}'),
                if (dates.isNotEmpty)
                  _info(context, Icons.date_range_rounded, 'Date range',
                      '${Dates.day(dates.first)} – ${Dates.day(dates.last)}'),
                ListTile(
                  leading: const Icon(Icons.currency_exchange_rounded),
                  title: const Text('Currency'),
                  subtitle: Text('${sc.meta.currency} — ${Currencies.names[sc.meta.currency] ?? ''}'),
                  trailing: sc.canEdit ? const Icon(Icons.chevron_right_rounded) : null,
                  onTap: sc.canEdit && sc.loaded ? () => _pickCurrency(context, sc) : null,
                ),
                _info(context, Icons.cloud_rounded, 'Stored in',
                    s.isOwner ? 'Your Google Drive' : "The owner's Google Drive"),
              ]),
            ),
          const SizedBox(height: 12),
          Card(
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.group_rounded),
                title: const Text('Collaborators'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => CollaboratorsScreen(sheet: s, backend: sc.backend),
                )),
              ),
              if (sc.canEdit)
                ListTile(
                  leading: const Icon(Icons.category_rounded),
                  title: const Text('Categories and subcategories'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) =>
                        ChangeNotifierProvider.value(value: sc, child: const CategoriesScreen()),
                  )),
                ),
              ListTile(
                leading: const Icon(Icons.table_view_rounded),
                title: const Text('Open in Google Sheets'),
                trailing: const Icon(Icons.open_in_new_rounded, size: 20),
                onTap: () => openInSheets(context, s),
              ),
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text('Copy link'),
                onTap: () => copyLink(context, s),
              ),
            ]),
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text('Manage', style: t.titleSmall),
          ),
          Card(
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.visibility_off_rounded),
                title: const Text('Remove from app'),
                subtitle: const Text(
                    'Hide it from your list. The spreadsheet and collaborators are not affected.'),
                onTap: () async {
                  if (await removeSheetFromApp(context, home, s)) backHome();
                },
              ),
              if (s.isOwner)
                ListTile(
                  leading: Icon(Icons.delete_forever_rounded, color: scheme.error),
                  title: Text('Delete spreadsheet', style: TextStyle(color: scheme.error)),
                  subtitle: const Text('Moves it to Google Drive trash for everyone.'),
                  onTap: () async {
                    if (await deleteSheet(context, home, s)) backHome();
                  },
                ),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _info(BuildContext context, IconData icon, String label, String value) {
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      subtitle: Text(value),
    );
  }

  Future<void> _pickCurrency(BuildContext context, SheetController sc) async {
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            for (final e in Currencies.names.entries)
              ListTile(
                leading: SizedBox(
                  width: 36,
                  child: Text(Currencies.symbol(e.key),
                      style: Theme.of(c).textTheme.titleMedium, textAlign: TextAlign.center),
                ),
                title: Text(e.value),
                subtitle: Text(e.key),
                trailing: e.key == sc.meta.currency ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(c, e.key),
              ),
          ]),
        ),
      ),
    );
    if (code == null || code == sc.meta.currency || !context.mounted) return;
    await withProgress(context, () => sc.saveMeta(sc.meta.copyWith(currency: code)));
  }
}
