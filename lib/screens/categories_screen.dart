import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/category.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';

/// Custom categories are stored in the spreadsheet, so every collaborator
/// sees the same set.
class CategoriesScreen extends StatelessWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final sheet = context.watch<SheetController>();
    final custom = sheet.meta.customCategories;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 110),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('Custom', style: t.titleSmall),
          ),
          if (custom.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'Add your own categories, such as Pets or Subscriptions. '
                  'They are shared with everyone in this spreadsheet.',
                  style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            )
          else
            Card(
              child: Column(children: [
                for (final c in custom)
                  ListTile(
                    leading: CategoryAvatar(c, size: 40),
                    title: Text(c.name),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () => _remove(context, sheet, c),
                    ),
                    onTap: () => _edit(context, sheet, c),
                  ),
              ]),
            ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text('Built-in', style: t.titleSmall),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in defaultCategories)
                    Chip(
                      avatar: Icon(c.icon, size: 18, color: c.color),
                      label: Text(c.name),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context, sheet, null),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New category'),
      ),
    );
  }

  Future<void> _remove(BuildContext context, SheetController sheet, CategoryDef c) async {
    final used = sheet.expenses.where((e) => e.category == c.name).length;
    final yes = await confirm(
      context,
      title: 'Delete "${c.name}"?',
      message: used == 0
          ? 'This category is not used by any expense.'
          : '$used expense${used == 1 ? '' : 's'} keep the name "${c.name}" but will show a generic icon.',
      action: 'Delete',
      destructive: true,
    );
    if (!yes || !context.mounted) return;
    await withProgress(
      context,
      () => sheet.saveMeta(sheet.meta.copyWith(
        customCategories: sheet.meta.customCategories.where((x) => x.name != c.name).toList(),
      )),
    );
  }

  Future<void> _edit(BuildContext context, SheetController sheet, CategoryDef? existing) async {
    final result = await showModalBottomSheet<CategoryDef>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CategoryEditor(existing: existing),
    );
    if (result == null || !context.mounted) return;
    final nameTaken = sheet.categories.all.any((c) =>
        c.name.toLowerCase() == result.name.toLowerCase() && c.name != existing?.name);
    if (nameTaken) {
      showSnack(context, 'A category named "${result.name}" already exists', error: true);
      return;
    }
    final list = [
      for (final c in sheet.meta.customCategories)
        if (c.name == existing?.name) result else c,
      if (existing == null) result,
    ];
    await withProgress(context, () => sheet.saveMeta(sheet.meta.copyWith(customCategories: list)));
  }
}

class _CategoryEditor extends StatefulWidget {
  const _CategoryEditor({this.existing});
  final CategoryDef? existing;

  @override
  State<_CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends State<_CategoryEditor> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late String _icon = widget.existing?.iconKey ?? 'tag';
  late Color _color = widget.existing?.color ?? customCategoryColors[5];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preview = CategoryDef(name: _name.text, iconKey: _icon, color: _color, isCustom: true);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              CategoryAvatar(preview, size: 52),
              const SizedBox(width: 14),
              Expanded(
                child: TextField(
                  controller: _name,
                  autofocus: widget.existing == null,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'Category name'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ]),
            const SizedBox(height: 20),
            Text('Icon', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in categoryIcons.entries)
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _icon = e.key),
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: _icon == e.key ? _color.withValues(alpha: 0.2) : null,
                        border: Border.all(
                          color: _icon == e.key ? _color : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      child: Icon(e.value, size: 22, color: _icon == e.key ? _color : null),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text('Colour', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final c in customCategoryColors)
                  GestureDetector(
                    onTap: () => setState(() => _color = c),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _color == c
                              ? Theme.of(context).colorScheme.onSurface
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                      child: _color == c
                          ? const Icon(Icons.check_rounded, color: Colors.white, size: 18)
                          : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _name.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(
                        context,
                        CategoryDef(
                          name: _name.text.trim(),
                          iconKey: _icon,
                          color: _color,
                          isCustom: true,
                        ),
                      ),
              child: Text(widget.existing == null ? 'Add category' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }
}
