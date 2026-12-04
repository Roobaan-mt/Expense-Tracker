import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../models/sheet_models.dart';
import '../services/auth_service.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';
import 'collaborators_screen.dart';
import 'create_sheet_screen.dart';
import 'settings_screen.dart';
import 'sheet_actions.dart';
import 'sheet_details_screen.dart';
import 'sheet_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final home = context.watch<HomeController>();
    final auth = context.watch<AuthService>();
    final user = auth.user!;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        body: NestedScrollView(
          headerSliverBuilder: (context, _) => [
            SliverAppBar(
              pinned: true,
              toolbarHeight: 72,
              titleSpacing: 20,
              title: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _greeting(),
                          style: t.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        Text(user.firstName, style: t.headlineSmall),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Add shared spreadsheet',
                    icon: const Icon(Icons.link_rounded),
                    onPressed: () => _join(context, home),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => _push(context, const SettingsScreen()),
                    child: UserAvatar(
                      name: user.name,
                      photoUrl: user.photoUrl,
                      radius: 20,
                    ),
                  ),
                ],
              ),
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(60),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: TabBar(
                      dividerColor: Colors.transparent,
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicator: BoxDecoration(
                        color: scheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(11),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      indicatorPadding: const EdgeInsets.all(4),
                      labelStyle: t.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      labelColor: scheme.onSurface,
                      unselectedLabelColor: scheme.onSurfaceVariant,
                      tabs: [
                        Tab(
                          text:
                              'My spreadsheets${home.loading ? '' : ' (${home.mine.length})'}',
                        ),
                        Tab(
                          text:
                              'Shared with me${home.loading ? '' : ' (${home.shared.length})'}',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          body: Builder(
            builder: (context) {
              if (home.loading) {
                return const SkeletonList(header: false, count: 5);
              }
              if (home.error != null && home.sheets.isEmpty) {
                return ErrorView(message: home.error!, onRetry: home.refresh);
              }
              return TabBarView(
                children: [
                  _SheetList(
                    sheets: home.mine,
                    empty: EmptyState(
                      icon: Icons.table_chart_rounded,
                      title: 'Create your first spreadsheet',
                      message:
                          'Each spreadsheet is a separate expense group, such as '
                          'Personal, Family or a trip.',
                      action: FilledButton.icon(
                        onPressed: () => _create(context),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('New spreadsheet'),
                      ),
                    ),
                  ),
                  _SheetList(
                    sheets: home.shared,
                    empty: EmptyState(
                      icon: Icons.group_rounded,
                      title: 'Nothing shared yet',
                      message:
                          'When someone invites you, open the link from the invitation '
                          'email here to add their spreadsheet.',
                      action: OutlinedButton.icon(
                        onPressed: () => _join(context, home),
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('Add with link'),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _create(context),
          icon: const Icon(Icons.add_rounded),
          label: const Text('New spreadsheet'),
        ),
      ),
    );
  }

  static String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning,';
    if (h < 17) return 'Good afternoon,';
    return 'Good evening,';
  }

  static void _push(BuildContext context, Widget screen) {
    final home = context.read<HomeController>();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            ChangeNotifierProvider.value(value: home, child: screen),
      ),
    );
  }

  static Future<void> _create(BuildContext context) async {
    final home = context.read<HomeController>();
    final created = await Navigator.of(context).push<SheetSummary>(
      MaterialPageRoute(
        builder: (_) => ChangeNotifierProvider.value(
          value: home,
          child: const CreateSheetScreen(),
        ),
      ),
    );
    if (created != null && context.mounted) openSheet(context, created);
  }

  static Future<void> _join(BuildContext context, HomeController home) async {
    final s = await joinSharedSheet(context, home);
    if (s != null && context.mounted) {
      DefaultTabController.maybeOf(context)?.animateTo(s.isOwner ? 0 : 1);
      openSheet(context, s);
    }
  }
}

void openSheet(BuildContext context, SheetSummary s) {
  final home = context.read<HomeController>();
  final backend = home.backend;
  final user = context.read<AuthService>().user!;
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: home),
          ChangeNotifierProvider(
            create: (_) =>
                SheetController(backend: backend, initial: s, user: user),
          ),
        ],
        child: const SheetScreen(),
      ),
    ),
  );
}

class _SheetList extends StatelessWidget {
  const _SheetList({required this.sheets, required this.empty});
  final List<SheetSummary> sheets;
  final Widget empty;

  @override
  Widget build(BuildContext context) {
    final home = context.read<HomeController>();
    return RefreshIndicator(
      onRefresh: home.refresh,
      child: sheets.isEmpty
          ? LayoutBuilder(
              builder: (_, c) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: SizedBox(height: c.maxHeight, child: empty),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: sheets.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, i) => FadeSlideIn(
                index: i,
                child: _SheetCard(sheet: sheets[i], index: i),
              ),
            ),
    );
  }
}

class _SheetCard extends StatelessWidget {
  const _SheetCard({required this.sheet, required this.index});
  final SheetSummary sheet;
  final int index;

  static const _gradients = [
    [Color(0xFF6366F1), Color(0xFF8B5CF6)],
    [Color(0xFF0EA5E9), Color(0xFF6366F1)],
    [Color(0xFF10B981), Color(0xFF0EA5E9)],
    [Color(0xFFF59E0B), Color(0xFFEF4444)],
    [Color(0xFFEC4899), Color(0xFF8B5CF6)],
    [Color(0xFF14B8A6), Color(0xFF22C55E)],
  ];

  IconData get _icon {
    final n = sheet.name.toLowerCase();
    if (n.contains('family') || n.contains('home')) {
      return Icons.family_restroom_rounded;
    }
    if (n.contains('trip') || n.contains('travel') || n.contains('vacation')) {
      return Icons.luggage_rounded;
    }
    if (n.contains('office') || n.contains('work') || n.contains('business')) {
      return Icons.work_rounded;
    }
    if (n.contains('personal') || n.contains('my ')) {
      return Icons.person_rounded;
    }
    return Icons.receipt_long_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final g = _gradients[sheet.name.hashCode.abs() % _gradients.length];
    final subtitle = sheet.unavailable
        ? 'No access — the owner may have removed you'
        : sheet.isOwner
        ? (sheet.isShared ? 'Shared · ' : 'Private · ') + _updated()
        : 'Owned by ${sheet.ownerName.isNotEmpty ? sheet.ownerName : sheet.ownerEmail}';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: sheet.unavailable
            ? () => _menu(context)
            : () => openSheet(context, sheet),
        onLongPress: () => _menu(context),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  gradient: sheet.unavailable
                      ? null
                      : LinearGradient(colors: g),
                  color: sheet.unavailable ? scheme.surfaceContainerHigh : null,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  sheet.unavailable ? Icons.lock_rounded : _icon,
                  color: sheet.unavailable
                      ? scheme.onSurfaceVariant
                      : Colors.white,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sheet.name,
                      style: t.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: t.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (!sheet.isOwner && !sheet.unavailable) ...[
                RoleChip(sheet.role),
                const SizedBox(width: 4),
              ],
              IconButton(
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: () => _menu(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _updated() => sheet.modifiedTime == null
      ? 'Google Sheet'
      : 'Updated ${Dates.ago(sheet.modifiedTime)}';

  void _menu(BuildContext context) {
    final home = context.read<HomeController>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  sheet.name,
                  style: Theme.of(c).textTheme.titleMedium,
                ),
              ),
              if (!sheet.unavailable) ...[
                ListTile(
                  leading: const Icon(Icons.open_in_new_rounded),
                  title: const Text('Open'),
                  onTap: () {
                    Navigator.pop(c);
                    openSheet(context, sheet);
                  },
                ),
                if (sheet.role.canEdit)
                  ListTile(
                    leading: const Icon(Icons.edit_rounded),
                    title: const Text('Rename'),
                    onTap: () {
                      Navigator.pop(c);
                      renameSheet(context, home, sheet);
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('Details'),
                  onTap: () {
                    Navigator.pop(c);
                    openSheetDetails(context, sheet);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.group_rounded),
                  title: Text(
                    sheet.isOwner ? 'Manage collaborators' : 'Collaborators',
                  ),
                  onTap: () {
                    Navigator.pop(c);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => CollaboratorsScreen(
                          sheet: sheet,
                          backend: home.backend,
                        ),
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.table_view_rounded),
                  title: const Text('Open in Google Sheets'),
                  onTap: () {
                    Navigator.pop(c);
                    openInSheets(context, sheet);
                  },
                ),
              ],
              ListTile(
                leading: const Icon(Icons.visibility_off_rounded),
                title: const Text('Remove from app'),
                subtitle: const Text(
                  'Hides it for you only. Nothing is deleted.',
                ),
                onTap: () {
                  Navigator.pop(c);
                  removeSheetFromApp(context, home, sheet);
                },
              ),
              if (sheet.isOwner)
                ListTile(
                  leading: Icon(
                    Icons.delete_forever_rounded,
                    color: Theme.of(c).colorScheme.error,
                  ),
                  title: Text(
                    'Delete spreadsheet',
                    style: TextStyle(color: Theme.of(c).colorScheme.error),
                  ),
                  onTap: () {
                    Navigator.pop(c);
                    deleteSheet(context, home, sheet);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}
