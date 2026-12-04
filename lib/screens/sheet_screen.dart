import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/controllers.dart';
import '../widgets/common.dart';
import 'collaborators_screen.dart';
import 'categories_screen.dart';
import 'dashboard_view.dart';
import 'expense_form_screen.dart';
import 'expense_list_view.dart';
import 'money_in_view.dart';
import 'sheet_actions.dart';
import 'sheet_details_screen.dart';

/// An open spreadsheet: Dashboard and Expenses tabs.
class SheetScreen extends StatefulWidget {
  const SheetScreen({super.key});

  @override
  State<SheetScreen> createState() => _SheetScreenState();
}

class _SheetScreenState extends State<SheetScreen> {
  int _tab = 0;
  final _query = ValueNotifier(const ExpenseQuery());

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _showExpensesFor(String category) {
    _query.value = ExpenseQuery(categories: {category});
    setState(() => _tab = 1);
  }

  void _push(Widget screen) {
    final sheet = context.read<SheetController>();
    final home = context.read<HomeController>();
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MultiProvider(providers: [
        ChangeNotifierProvider.value(value: sheet),
        ChangeNotifierProvider.value(value: home),
      ], child: screen),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final sheet = context.watch<SheetController>();
    final home = context.read<HomeController>();
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(sheet.summary.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (!sheet.canEdit && sheet.loaded)
              Text('View only',
                  style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Collaborators',
            icon: const Icon(Icons.group_add_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => CollaboratorsScreen(sheet: sheet.summary, backend: sheet.backend),
            )),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'refresh':
                  sheet.load();
                case 'details':
                  _push(SheetDetailsScreen(sheet: sheet.summary));
                case 'categories':
                  _push(const CategoriesScreen());
                case 'rename':
                  final name = await promptText(context,
                      title: 'Rename spreadsheet', initial: sheet.summary.name);
                  if (name != null && name.isNotEmpty && context.mounted) {
                    await withProgress(context, () async {
                      await sheet.rename(name);
                      home.updateLocal(sheet.summary);
                    });
                  }
                case 'open':
                  openInSheets(context, sheet.summary);
                case 'design':
                  final problems = await withProgress(context, sheet.refreshLayout);
                  if (problems == null || !context.mounted) return;
                  if (problems.isEmpty) {
                    showSnack(context, 'Google Sheet design updated');
                  } else {
                    showDialog<void>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('Updated, with some problems'),
                        content: SingleChildScrollView(
                          child: SelectableText(problems.join('\n\n')),
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK')),
                        ],
                      ),
                    );
                  }
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'refresh', child: Text('Refresh')),
              const PopupMenuItem(value: 'details', child: Text('Spreadsheet details')),
              if (sheet.canEdit) ...[
                const PopupMenuItem(value: 'rename', child: Text('Rename')),
                const PopupMenuItem(value: 'categories', child: Text('Categories and subcategories')),
                const PopupMenuItem(value: 'design', child: Text('Rebuild sheet design')),
              ],
              const PopupMenuItem(value: 'open', child: Text('Open in Google Sheets')),
            ],
          ),
        ],
      ),
      body: Builder(builder: (context) {
        if (!sheet.loaded && sheet.loading) return const SkeletonList();
        if (!sheet.loaded && sheet.error != null) {
          return ErrorView(message: sheet.error!, onRetry: sheet.load);
        }
        return Column(
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              child: sheet.loading
                  ? const LinearProgressIndicator(minHeight: 2)
                  : const SizedBox(width: double.infinity),
            ),
            if (sheet.error != null && sheet.loaded)
              MaterialBanner(
                content: Text(sheet.error!),
                actions: [TextButton(onPressed: sheet.load, child: const Text('Retry'))],
              ),
            Expanded(
              child: IndexedStack(
                index: _tab,
                children: [
                  DashboardView(onCategoryTap: _showExpensesFor),
                  ExpenseListView(query: _query),
                  const MoneyInView(),
                ],
              ),
            ),
          ],
        );
      }),
      floatingActionButton: sheet.loaded && sheet.canEdit
          ? FloatingActionButton.extended(
              heroTag: 'add-expense',
              onPressed: () =>
                  _tab == 2 ? openMoneyInForm(context) : _push(const ExpenseFormScreen()),
              icon: const Icon(Icons.add_rounded),
              label: Text(_tab == 2 ? 'Add money in' : 'Add expense'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.space_dashboard_outlined),
            selectedIcon: Icon(Icons.space_dashboard_rounded),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: 'Expenses',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet_rounded),
            label: 'Money in',
          ),
        ],
      ),
    );
  }
}
