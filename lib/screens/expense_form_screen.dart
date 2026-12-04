import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../models/category.dart';
import '../models/expense.dart';
import '../models/sheet_models.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';
import 'carry_over.dart';
import 'categories_screen.dart';

/// Add (when [expense] is null) or edit an expense.
class ExpenseFormScreen extends StatefulWidget {
  const ExpenseFormScreen({super.key, this.expense});
  final Expense? expense;

  @override
  State<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _ExpenseFormScreenState extends State<ExpenseFormScreen> {
  late final SheetController sheet = context.read<SheetController>();
  late final _amount = TextEditingController(
    text: widget.expense == null ? '' : _trim(widget.expense!.amount),
  );
  late final _description = TextEditingController(text: widget.expense?.description ?? '');
  late final _notes = TextEditingController(text: widget.expense?.notes ?? '');
  late DateTime _date = widget.expense?.date ?? Dates.today();
  late String? _category = widget.expense?.category;
  late String _subcategory = widget.expense?.subcategory ?? '';
  late String _method = widget.expense?.paymentMethod ?? 'UPI';
  late String _paidBy = widget.expense?.paidBy ?? sheet.user.name;
  bool _saving = false;

  bool get _isEdit => widget.expense != null;

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amount.text.replaceAll(',', '').trim());
    if (amount == null || amount <= 0) {
      showSnack(context, 'Enter an amount greater than zero', error: true);
      return;
    }
    if (_category == null) {
      showSnack(context, 'Choose a category', error: true);
      return;
    }
    setState(() => _saving = true);
    final nav = Navigator.of(context);
    // First entry of a new month: offer to carry over last month's balance.
    final offer = _isEdit ? null : sheet.pendingCarryOver(_date);
    try {
      if (_isEdit) {
        await sheet.updateExpense(
          widget.expense!,
          widget.expense!.copyWith(
            date: _date,
            amount: amount,
            category: _category,
            subcategory: _subcategory,
            description: _description.text.trim(),
            paidBy: _paidBy,
            paymentMethod: _method,
            notes: _notes.text.trim(),
          ),
        );
      } else {
        await sheet.addExpense(sheet.newExpense(
          date: _date,
          amount: amount,
          category: _category!,
          subcategory: _subcategory,
          description: _description.text.trim(),
          paidBy: _paidBy,
          paymentMethod: _method,
          notes: _notes.text.trim(),
        ));
      }
      if (!mounted) return;
      HapticFeedback.lightImpact();
      nav.pop(true);
      showSnack(context, _isEdit ? 'Expense updated' : 'Saved to ${Expense.monthTitle(_date)}');
      if (offer != null && nav.context.mounted) {
        await offerCarryOver(nav.context, sheet, offer);
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addSubcategory() async {
    final name = await createSubcategory(context, sheet, _category!);
    if (name != null && mounted) setState(() => _subcategory = name);
  }

  Future<void> _addCategory() async {
    final created = await createCategory(context, sheet);
    if (created != null && mounted) {
      setState(() {
        _category = created.name;
        _subcategory = '';
      });
    }
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(DateTime.now().year + 1, 12, 31),
      helpText: 'Expense date',
    );
    if (d != null) setState(() => _date = DateTime(d.year, d.month, d.day));
  }

  Future<void> _pickPayer() async {
    final controller = TextEditingController();
    final payers = sheet.payers;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (c) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Paid by', style: Theme.of(c).textTheme.titleMedium),
            ),
            for (final p in payers)
              ListTile(
                leading: UserAvatar(name: p, radius: 16),
                title: Text(p),
                trailing: p == _paidBy ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(c, p),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: TextField(
                controller: controller,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  hintText: 'Someone else…',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.check_rounded),
                    onPressed: () => Navigator.pop(c, controller.text.trim()),
                  ),
                ),
                onSubmitted: (v) => Navigator.pop(c, v.trim()),
              ),
            ),
          ]),
        ),
      ),
    );
    if (r != null && r.isNotEmpty) setState(() => _paidBy = r);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final money = Money(sheet.meta.currency);
    final today = Dates.today();
    final yesterday = today.subtract(const Duration(days: 1));

    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? 'Edit expense' : 'Add expense')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          // Amount
          Container(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(children: [
              Text('Amount', style: t.labelLarge?.copyWith(color: scheme.onPrimaryContainer)),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(money.symbol,
                      style: t.headlineMedium?.copyWith(color: scheme.onPrimaryContainer)),
                  const SizedBox(width: 6),
                  IntrinsicWidth(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 80),
                      child: TextField(
                        controller: _amount,
                        autofocus: !_isEdit,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'^\d*[.,]?\d{0,2}')),
                        ],
                        style: t.displaySmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: scheme.onPrimaryContainer,
                        ),
                        decoration: const InputDecoration(
                          hintText: '0',
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ]),
          ),
          const SizedBox(height: 24),

          _Label('Category'),
          // All categories stay visible. The chosen one ends its row, and its
          // subcategories follow directly beneath it, before the rest.
          Builder(builder: (context) {
            final all = sheet.categories.all;
            final selected = all.indexWhere((c) => c.name == _category);
            Widget chip(CategoryDef c) => ChoiceChip(
                  avatar: Icon(c.icon, size: 18, color: _category == c.name ? null : c.color),
                  label: Text(c.name),
                  selected: _category == c.name,
                  selectedColor: c.color.withValues(alpha: 0.22),
                  showCheckmark: false,
                  onSelected: (_) => setState(() {
                    if (_category != c.name) _subcategory = '';
                    _category = c.name;
                  }),
                );
            final newChip = ActionChip(
              avatar: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New'),
              onPressed: _addCategory,
            );
            if (selected < 0) {
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [for (final c in all) chip(c), newChip],
              );
            }
            final current = all[selected];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final c in all.take(selected + 1)) chip(c)],
                ),
                Container(
                  margin: const EdgeInsets.only(top: 8, bottom: 12, left: 6),
                  padding: const EdgeInsets.only(left: 12),
                  decoration: BoxDecoration(
                    border: Border(left: BorderSide(color: current.color, width: 3)),
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final sub in {
                        ...current.subcategories,
                        if (_subcategory.isNotEmpty) _subcategory,
                      })
                        ChoiceChip(
                          label: Text(sub),
                          selected: _subcategory == sub,
                          visualDensity: VisualDensity.compact,
                          onSelected: (v) => setState(() => _subcategory = v ? sub : ''),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('New subcategory'),
                        visualDensity: VisualDensity.compact,
                        onPressed: _addSubcategory,
                      ),
                    ],
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final c in all.skip(selected + 1)) chip(c), newChip],
                ),
              ],
            );
          }),
          const SizedBox(height: 24),

          _Label('Date'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            ChoiceChip(
              label: const Text('Today'),
              selected: _date == today,
              onSelected: (_) => setState(() => _date = today),
            ),
            ChoiceChip(
              label: const Text('Yesterday'),
              selected: _date == yesterday,
              onSelected: (_) => setState(() => _date = yesterday),
            ),
            ActionChip(
              avatar: const Icon(Icons.calendar_today_rounded, size: 16),
              label: Text(_date == today || _date == yesterday ? 'Pick date' : Dates.weekday(_date)),
              onPressed: _pickDate,
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Text('Will be saved in ${Expense.monthTitle(_date)}',
                style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
          const SizedBox(height: 24),

          _Label('Description (optional)'),
          TextField(
            controller: _description,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'Any extra detail',
              prefixIcon: Icon(Icons.short_text_rounded),
            ),
          ),
          const SizedBox(height: 24),

          _Label('Payment method'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in PaymentMethods.all)
                ChoiceChip(
                  avatar: Icon(PaymentMethods.icon(m), size: 18),
                  label: Text(m),
                  selected: _method == m,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _method = m),
                ),
            ],
          ),
          const SizedBox(height: 24),

          _Label('Paid by'),
          Material(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(16),
            child: ListTile(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              leading: UserAvatar(name: _paidBy, radius: 16),
              title: Text(_paidBy),
              trailing: const Icon(Icons.expand_more_rounded),
              onTap: _pickPayer,
            ),
          ),
          const SizedBox(height: 24),

          _Label('Notes'),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Optional'),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 12 + MediaQuery.viewInsetsOf(context).bottom * 0),
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Text(_isEdit ? 'Save changes' : 'Save expense'),
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10, left: 4),
        child: Text(text, style: Theme.of(context).textTheme.labelLarge),
      );
}
