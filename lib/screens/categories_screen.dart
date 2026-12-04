import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/category.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';
import 'sheet_actions.dart';

/// Shows the category editor and saves a new custom category.
/// Returns it, or null if cancelled or the name is taken.
Future<CategoryDef?> createCategory(BuildContext context, SheetController sheet) async {
  final result = await showModalBottomSheet<CategoryDef>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _CategoryEditor(),
  );
  if (result == null || !context.mounted) return null;
  if (sheet.categories.contains(result.name)) {
    showSnack(context, 'A category named "${result.name}" already exists', error: true);
    return null;
  }
  final ok = await withProgress(context, () async {
    await sheet.saveMeta(sheet.meta.copyWith(
      customCategories: [...sheet.meta.customCategories, result],
    ));
    return true;
  });
  return ok == true ? result : null;
}

/// Asks for a subcategory name and adds it to [category]. Returns the name
/// to select (an existing one if it was already there), or null if cancelled.
Future<String?> createSubcategory(
    BuildContext context, SheetController sheet, String category) async {
  final name = await promptText(
    context,
    title: 'New subcategory in $category',
    hint: 'e.g. Sweets',
    action: 'Add',
  );
  if (name == null || name.isEmpty || !context.mounted) return null;
  final existing = sheet.categories
      .subcategoriesOf(category)
      .where((s) => s.toLowerCase() == name.toLowerCase());
  if (existing.isNotEmpty) return existing.first;
  try {
    await sheet.addSubcategory(category, name);
    return name;
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e), error: true);
    return null;
  }
}

/// Categories and subcategories. Anything added here is stored in the
/// spreadsheet, so every collaborator and the Google Sheet itself share it.
class CategoriesScreen extends StatelessWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final sheet = context.watch<SheetController>();
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final all = sheet.categories.all;
    // Your own categories first.
    final ordered = [...all.where((c) => c.isCustom), ...all.where((c) => !c.isCustom)];

    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 110),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Text(
              'Add your own categories and subcategories. They are saved in the spreadsheet, '
              'so collaborators and the Google Sheet (dropdowns and Dashboard) use them too.',
              style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (final c in ordered) _CategoryTile(category: c, sheet: sheet),
            ]),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => createCategory(context, sheet),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New category'),
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.category, required this.sheet});
  final CategoryDef category;
  final SheetController sheet;

  @override
  Widget build(BuildContext context) {
    final added = sheet.meta.customSubcategories[category.name] ?? const <String>[];
    final count = category.subcategories.length;
    return ExpansionTile(
      shape: const Border(),
      leading: CategoryAvatar(category, size: 40),
      title: Text(category.name),
      subtitle: Text([
        if (category.isCustom) 'Yours',
        count == 0 ? 'No subcategories' : '$count subcategor${count == 1 ? 'y' : 'ies'}',
      ].join(' · ')),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final sub in category.subcategories)
              added.contains(sub)
                  ? InputChip(label: Text(sub), onDeleted: () => _removeSub(context, sub))
                  : Chip(label: Text(sub)),
            ActionChip(
              avatar: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add subcategory'),
              onPressed: () => createSubcategory(context, sheet, category.name),
            ),
          ],
        ),
        if (category.isCustom)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              TextButton.icon(
                onPressed: () => _edit(context),
                icon: const Icon(Icons.edit_rounded, size: 18),
                label: const Text('Edit'),
              ),
              TextButton.icon(
                onPressed: () => _remove(context),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('Delete category'),
              ),
            ]),
          ),
      ],
    );
  }

  Future<void> _removeSub(BuildContext context, String sub) async {
    final yes = await confirm(
      context,
      title: 'Remove "$sub"?',
      message: 'Expenses already using it keep the name. It is only removed from the '
          'list of choices.',
      action: 'Remove',
      destructive: true,
    );
    if (!yes || !context.mounted) return;
    await withProgress(context, () => sheet.removeSubcategory(category.name, sub));
  }

  Future<void> _remove(BuildContext context) async {
    final c = category;
    final used = sheet.expenses.where((e) => e.category == c.name).length;
    final yes = await confirm(
      context,
      title: 'Delete "${c.name}"?',
      message: used == 0
          ? 'This category is not used by any expense.'
          : '$used expense${used == 1 ? '' : 's'} use "${c.name}", so it will come back '
              'the next time the spreadsheet loads. Move those expenses to another category first.',
      action: 'Delete',
      destructive: true,
    );
    if (!yes || !context.mounted) return;
    await withProgress(
      context,
      () => sheet.saveMeta(sheet.meta.copyWith(
        customCategories: sheet.meta.customCategories.where((x) => x.name != c.name).toList(),
        customSubcategories: {
          for (final e in sheet.meta.customSubcategories.entries)
            if (e.key != c.name) e.key: e.value,
        },
      )),
    );
  }

  Future<void> _edit(BuildContext context) async {
    final existing = category;
    final result = await showModalBottomSheet<CategoryDef>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CategoryEditor(existing: existing),
    );
    if (result == null || !context.mounted) return;
    if (result.name.toLowerCase() != existing.name.toLowerCase() &&
        sheet.categories.contains(result.name)) {
      showSnack(context, 'A category named "${result.name}" already exists', error: true);
      return;
    }
    final renamed = result.name != existing.name;
    await withProgress(
      context,
      () => sheet.saveMeta(sheet.meta.copyWith(
        customCategories: [
          for (final c in sheet.meta.customCategories)
            if (c.name == existing.name) result else c,
        ],
        // Keep its subcategories under the new name.
        customSubcategories: {
          for (final e in sheet.meta.customSubcategories.entries)
            (renamed && e.key == existing.name ? result.name : e.key): e.value,
        },
      )),
    );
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
