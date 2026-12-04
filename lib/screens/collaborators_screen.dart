import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/sheet_models.dart';
import '../services/auth_service.dart';
import '../services/backend.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';

class CollaboratorsScreen extends StatelessWidget {
  const CollaboratorsScreen({super.key, required this.sheet, required this.backend});
  final SheetSummary sheet;
  final ExpenseBackend backend;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => MembersController(backend, sheet.id),
      child: _CollaboratorsBody(sheet: sheet),
    );
  }
}

class _CollaboratorsBody extends StatelessWidget {
  const _CollaboratorsBody({required this.sheet});
  final SheetSummary sheet;

  @override
  Widget build(BuildContext context) {
    final members = context.watch<MembersController>();
    final me = context.read<AuthService>().user;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final canManage = sheet.isOwner;

    return Scaffold(
      appBar: AppBar(title: const Text('Collaborators')),
      body: RefreshIndicator(
        onRefresh: members.refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 110),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
              child: Text(
                canManage
                    ? 'People you invite get access to "${sheet.name}" in Google Drive and '
                        'receive an email with the link.'
                    : 'Only the owner can invite people or change access.',
                style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            if (members.loading)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (members.error != null && members.members.isEmpty)
              ErrorView(message: members.error!, onRetry: members.refresh)
            else
              Card(
                child: Column(children: [
                  for (final m in members.members)
                    ListTile(
                      leading: UserAvatar(name: m.displayName, photoUrl: m.photoUrl),
                      title: Text(
                        m.displayName +
                            (me != null && m.email.toLowerCase() == me.email.toLowerCase()
                                ? ' (you)'
                                : ''),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(m.email, maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: canManage && m.role != SheetRole.owner && m.permissionId != null
                          ? _RoleMenu(member: m)
                          : RoleChip(m.role),
                    ),
                ]),
              ),
            const SizedBox(height: 20),
            Card(
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.link_rounded),
                  title: const Text('Copy spreadsheet link'),
                  subtitle: const Text(
                      'Invitees paste this in the app under "Add shared spreadsheet".'),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: sheet.url));
                    if (context.mounted) showSnack(context, 'Link copied');
                  },
                ),
              ]),
            ),
            const SizedBox(height: 20),
            const _RoleLegend(),
          ],
        ),
      ),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              onPressed: () => _invite(context),
              icon: const Icon(Icons.person_add_rounded),
              label: const Text('Invite'),
            )
          : null,
    );
  }

  Future<void> _invite(BuildContext context) async {
    final members = context.read<MembersController>();
    final email = TextEditingController();
    var role = SheetRole.editor;
    final result = await showModalBottomSheet<(String, SheetRole)>(
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setState) => Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(c).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Invite someone', style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 16),
              TextField(
                controller: email,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  hintText: 'name@gmail.com',
                  prefixIcon: Icon(Icons.alternate_email_rounded),
                ),
              ),
              const SizedBox(height: 16),
              SegmentedButton<SheetRole>(
                segments: const [
                  ButtonSegment(
                    value: SheetRole.editor,
                    label: Text('Editor'),
                    icon: Icon(Icons.edit_rounded),
                  ),
                  ButtonSegment(
                    value: SheetRole.viewer,
                    label: Text('Viewer'),
                    icon: Icon(Icons.visibility_rounded),
                  ),
                ],
                selected: {role},
                onSelectionChanged: (s) => setState(() => role = s.first),
              ),
              const SizedBox(height: 8),
              Text(
                role == SheetRole.editor
                    ? 'Can add, edit and delete expenses.'
                    : 'Can see expenses and dashboards only.',
                style: Theme.of(c).textTheme.bodySmall,
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () {
                  final v = email.text.trim();
                  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
                    showSnack(c, 'Enter a valid email address', error: true);
                    return;
                  }
                  Navigator.pop(c, (v, role));
                },
                child: const Text('Send invite'),
              ),
            ],
          ),
        ),
      ),
    );
    if (result == null || !context.mounted) return;
    final ok = await withProgress(context, () async {
      await members.invite(
        result.$1,
        result.$2,
        message: 'I\'ve shared "${sheet.name}" with you in Expense Tracker. '
            'Open the app, tap "Add shared spreadsheet" and paste this link: ${sheet.url}',
      );
      return true;
    });
    if (ok == true && context.mounted) showSnack(context, 'Invitation sent to ${result.$1}');
  }
}

class _RoleMenu extends StatelessWidget {
  const _RoleMenu({required this.member});
  final Member member;

  @override
  Widget build(BuildContext context) {
    final members = context.read<MembersController>();
    return PopupMenuButton<String>(
      tooltip: 'Change access',
      onSelected: (v) async {
        if (v == 'remove') {
          final yes = await confirm(
            context,
            title: 'Remove ${member.displayName}?',
            message: 'They will lose access to this spreadsheet. Their past expenses stay.',
            action: 'Remove',
            destructive: true,
          );
          if (!yes || !context.mounted) return;
          await withProgress(context, () => members.remove(member));
        } else {
          final role = SheetRoleX.parse(v);
          if (role == member.role) return;
          await withProgress(context, () => members.changeRole(member, role));
        }
      },
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: 'editor',
          checked: member.role == SheetRole.editor,
          child: const Text('Editor'),
        ),
        CheckedPopupMenuItem(
          value: 'viewer',
          checked: member.role == SheetRole.viewer,
          child: const Text('Viewer'),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'remove', child: Text('Remove access')),
      ],
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        RoleChip(member.role),
        const Icon(Icons.arrow_drop_down_rounded),
      ]),
    );
  }
}

class _RoleLegend extends StatelessWidget {
  const _RoleLegend();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    Widget row(SheetRole r, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            SizedBox(width: 72, child: Align(alignment: Alignment.centerLeft, child: RoleChip(r))),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text, style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(children: [
        row(SheetRole.owner, 'Full control, including sharing and deleting.'),
        row(SheetRole.editor, 'Add, edit and delete expenses.'),
        row(SheetRole.viewer, 'View expenses and dashboards.'),
      ]),
    );
  }
}
