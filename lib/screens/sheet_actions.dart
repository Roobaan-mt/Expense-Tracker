import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/sheet_models.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';

Future<String?> promptText(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String action = 'Save',
  String? helper,
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      scrollable: true,
      content: TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: hint, helperText: helper, helperMaxLines: 3),
        onSubmitted: (v) => Navigator.pop(c, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: () => Navigator.pop(c, controller.text.trim()),
          child: Text(action),
        ),
      ],
    ),
  );
}

Future<bool> renameSheet(BuildContext context, HomeController home, SheetSummary s) async {
  final name = await promptText(context, title: 'Rename spreadsheet', initial: s.name);
  if (name == null || name.isEmpty || name == s.name || !context.mounted) return false;
  final ok = await withProgress(context, () async {
    await home.rename(s, name);
    return true;
  });
  return ok ?? false;
}

/// Hides the spreadsheet for this user only.
Future<bool> removeSheetFromApp(BuildContext context, HomeController home, SheetSummary s) async {
  final yes = await confirm(
    context,
    title: 'Remove from app?',
    message: '"${s.name}" will be hidden from your list on all your devices. '
        'The spreadsheet itself is not deleted and collaborators are not affected. '
        'You can bring it back from Settings › Hidden spreadsheets.',
    action: 'Remove',
  );
  if (!yes || !context.mounted) return false;
  final ok = await withProgress(context, () async {
    await home.removeFromApp(s);
    return true;
  });
  if (ok == true && context.mounted) showSnack(context, 'Removed "${s.name}" from the app');
  return ok ?? false;
}

/// Permanently deletes (trashes) the spreadsheet. Owner only.
Future<bool> deleteSheet(BuildContext context, HomeController home, SheetSummary s) async {
  final controller = TextEditingController();
  final scheme = Theme.of(context).colorScheme;
  final yes = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        icon: Icon(Icons.delete_forever_rounded, color: scheme.error, size: 32),
        title: const Text('Delete spreadsheet?'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '"${s.name}" and all of its expenses will be moved to your Google Drive '
              'trash. Every collaborator loses access. You can restore it from '
              'Drive trash within 30 days.',
            ),
            const SizedBox(height: 16),
            Text('Type DELETE to confirm', style: Theme.of(c).textTheme.labelLarge),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
              minimumSize: const Size(64, 44),
            ),
            onPressed: controller.text.trim().toUpperCase() == 'DELETE'
                ? () => Navigator.pop(c, true)
                : null,
            child: const Text('Delete'),
          ),
        ],
      ),
    ),
  );
  if (yes != true || !context.mounted) return false;
  final ok = await withProgress(context, () async {
    await home.delete(s);
    return true;
  });
  if (ok == true && context.mounted) showSnack(context, 'Deleted "${s.name}"');
  return ok ?? false;
}

Future<void> openInSheets(BuildContext context, SheetSummary s) async {
  final ok = await launchUrl(Uri.parse(s.url), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) showSnack(context, 'Could not open Google Sheets', error: true);
}

Future<void> copyLink(BuildContext context, SheetSummary s) async {
  await Clipboard.setData(ClipboardData(text: s.url));
  if (context.mounted) showSnack(context, 'Link copied');
}

Future<SheetSummary?> joinSharedSheet(BuildContext context, HomeController home) async {
  final link = await promptText(
    context,
    title: 'Add a shared spreadsheet',
    hint: 'https://docs.google.com/spreadsheets/d/…',
    action: 'Add',
    helper: 'Paste the link from the invitation email you received, '
        'or ask the owner to copy it from Collaborators.',
  );
  if (link == null || link.isEmpty || !context.mounted) return null;
  return withProgress(context, () => home.join(link));
}
