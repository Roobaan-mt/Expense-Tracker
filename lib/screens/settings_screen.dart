import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../models/sheet_models.dart';
import '../services/auth_service.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final settings = context.watch<SettingsController>();
    final user = auth.user;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final demo = auth.status == AuthStatus.demo;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          if (user != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Row(children: [
                  UserAvatar(name: user.name, photoUrl: user.photoUrl, radius: 30),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(user.name, style: t.titleLarge),
                      Text(user.email,
                          style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                      if (demo) ...[
                        const SizedBox(height: 6),
                        const Chip(label: Text('Demo mode — data is not saved')),
                      ],
                    ]),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 20),
          _Header('Appearance'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                      value: ThemeMode.system,
                      icon: Icon(Icons.brightness_auto_rounded),
                      label: Text('System')),
                  ButtonSegment(
                      value: ThemeMode.light,
                      icon: Icon(Icons.light_mode_rounded),
                      label: Text('Light')),
                  ButtonSegment(
                      value: ThemeMode.dark,
                      icon: Icon(Icons.dark_mode_rounded),
                      label: Text('Dark')),
                ],
                selected: {settings.themeMode},
                onSelectionChanged: (s) => settings.setThemeMode(s.first),
              ),
            ),
          ),
          const SizedBox(height: 20),
          _Header('Preferences'),
          Card(
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.currency_exchange_rounded),
                title: const Text('Default currency for new spreadsheets'),
                subtitle: Text(
                    '${settings.defaultCurrency} — ${Currencies.names[settings.defaultCurrency]}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _pickCurrency(context, settings),
              ),
              ListTile(
                leading: const Icon(Icons.visibility_off_rounded),
                title: const Text('Hidden spreadsheets'),
                subtitle: const Text('Spreadsheets you removed from the app'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  final home = context.read<HomeController>();
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => _HiddenSheetsScreen(home: home),
                  ));
                },
              ),
            ]),
          ),
          const SizedBox(height: 20),
          _Header('Your data'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.shield_rounded, color: scheme.primary),
                  const SizedBox(width: 10),
                  Text('Stored safely in Google Drive', style: t.titleSmall),
                ]),
                const SizedBox(height: 10),
                Text(
                  'Every expense spreadsheet is a regular Google Sheet in its owner\'s Drive. '
                  'This app has no servers of its own and can only access files it created '
                  'or that you add. Signing out or uninstalling never deletes any data, and '
                  'your spreadsheets are available on every device you sign in to.',
                  style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: scheme.error),
            onPressed: () async {
              final yes = await confirm(
                context,
                title: demo ? 'Leave demo?' : 'Sign out?',
                message: demo
                    ? 'Demo data will be discarded.'
                    : 'Your spreadsheets stay in Google Drive. Sign in again any time to pick up where you left off.',
                action: demo ? 'Leave' : 'Sign out',
              );
              if (!yes || !context.mounted) return;
              Navigator.of(context).popUntil((r) => r.isFirst);
              await auth.signOut();
            },
            icon: const Icon(Icons.logout_rounded),
            label: Text(demo ? 'Leave demo' : 'Sign out'),
          ),
          const SizedBox(height: 16),
          Center(
            child: Text('Expense Tracker 1.0',
                style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }

  Future<void> _pickCurrency(BuildContext context, SettingsController settings) async {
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
                      textAlign: TextAlign.center, style: Theme.of(c).textTheme.titleMedium),
                ),
                title: Text(e.value),
                subtitle: Text(e.key),
                trailing:
                    e.key == settings.defaultCurrency ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(c, e.key),
              ),
          ]),
        ),
      ),
    );
    if (code != null) settings.setDefaultCurrency(code);
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall),
      );
}

class _HiddenSheetsScreen extends StatefulWidget {
  const _HiddenSheetsScreen({required this.home});
  final HomeController home;

  @override
  State<_HiddenSheetsScreen> createState() => _HiddenSheetsScreenState();
}

class _HiddenSheetsScreenState extends State<_HiddenSheetsScreen> {
  late Future<List<SheetSummary>> _future = widget.home.backend.listHiddenSheets();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Hidden spreadsheets')),
      body: FutureBuilder<List<SheetSummary>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return ErrorView(
              message: errorText(snap.error!),
              onRetry: () => setState(() => _future = widget.home.backend.listHiddenSheets()),
            );
          }
          final list = snap.data!;
          if (list.isEmpty) {
            return const EmptyState(
              icon: Icons.visibility_rounded,
              title: 'Nothing hidden',
              message: 'Spreadsheets you remove from the app will appear here so you can restore them.',
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Column(children: [
                  for (final s in list)
                    ListTile(
                      leading: const Icon(Icons.table_chart_rounded),
                      title: Text(s.name),
                      trailing: TextButton(
                        onPressed: () async {
                          await withProgress(context, () => widget.home.restore(s.id));
                          if (!mounted) return;
                          setState(() => _future = widget.home.backend.listHiddenSheets());
                          showSnack(this.context, 'Restored "${s.name}"');
                        },
                        child: const Text('Restore'),
                      ),
                    ),
                ]),
              ),
            ],
          );
        },
      ),
    );
  }
}
