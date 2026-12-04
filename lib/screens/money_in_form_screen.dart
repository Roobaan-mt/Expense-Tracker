import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../models/expense.dart';
import '../models/money_in.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';
import 'carry_over.dart';

/// Add (when [entry] is null) or edit a money-in entry.
class MoneyInFormScreen extends StatefulWidget {
  const MoneyInFormScreen({super.key, this.entry, this.initialDate});
  final MoneyIn? entry;
  final DateTime? initialDate;

  @override
  State<MoneyInFormScreen> createState() => _MoneyInFormScreenState();
}

class _MoneyInFormScreenState extends State<MoneyInFormScreen> {
  late final SheetController sheet = context.read<SheetController>();
  late final _amount = TextEditingController(
    text: widget.entry == null ? '' : _trim(widget.entry!.amount),
  );
  late final _description = TextEditingController(text: widget.entry?.description ?? '');
  late final _account = TextEditingController(text: widget.entry?.account ?? '');
  late final _notes = TextEditingController(text: widget.entry?.notes ?? '');
  late DateTime _date = widget.entry?.date ?? widget.initialDate ?? Dates.today();
  late String _type = widget.entry?.type ?? MoneyIn.income;
  bool _saving = false;

  bool get _isEdit => widget.entry != null;

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _account.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amount.text.replaceAll(',', '').trim());
    if (amount == null || amount <= 0) {
      showSnack(context, 'Enter an amount greater than zero', error: true);
      return;
    }
    setState(() => _saving = true);
    final nav = Navigator.of(context);
    // An opening balance typed by hand replaces the carry-over offer.
    final offer = !_isEdit && _type != MoneyIn.openingBalance ? sheet.pendingCarryOver(_date) : null;
    try {
      if (_isEdit) {
        await sheet.updateMoneyIn(widget.entry!.copyWith(
          date: _date,
          amount: amount,
          type: _type,
          description: _description.text.trim(),
          account: _account.text.trim(),
          notes: _notes.text.trim(),
        ));
      } else {
        await sheet.addMoneyIn(sheet.newMoneyIn(
          date: _date,
          amount: amount,
          type: _type,
          description: _description.text.trim(),
          account: _account.text.trim(),
          notes: _notes.text.trim(),
        ));
      }
      if (!mounted) return;
      HapticFeedback.lightImpact();
      nav.pop(true);
      showSnack(context, _isEdit ? 'Entry updated' : 'Saved to ${Expense.monthTitle(_date)}');
      if (offer != null && nav.context.mounted) {
        await offerCarryOver(nav.context, sheet, offer);
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final yes = await confirm(
      context,
      title: 'Delete this entry?',
      message: 'It is removed from the spreadsheet for everyone.',
      action: 'Delete',
      destructive: true,
    );
    if (!yes || !mounted) return;
    final nav = Navigator.of(context);
    final ok = await withProgress(context, () async {
      await sheet.deleteMoneyIn(widget.entry!);
      return true;
    });
    if (ok == true) nav.pop();
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(DateTime.now().year + 1, 12, 31),
    );
    if (d != null) setState(() => _date = DateTime(d.year, d.month, d.day));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final money = Money(sheet.meta.currency);
    final accounts = sheet.accounts;

    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 10, left: 4),
          child: Text(text, style: t.labelLarge),
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit money in' : 'Add money in'),
        actions: [
          if (_isEdit && sheet.canEdit)
            IconButton(
              tooltip: 'Delete',
              icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
              onPressed: _delete,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(children: [
              Text('Amount', style: t.labelLarge?.copyWith(color: scheme.onSecondaryContainer)),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(money.symbol,
                      style: t.headlineMedium?.copyWith(color: scheme.onSecondaryContainer)),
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
                          color: scheme.onSecondaryContainer,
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
          label('Type'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final type in MoneyIn.types)
                ChoiceChip(
                  avatar: Icon(MoneyIn.icon(type), size: 18),
                  label: Text(type),
                  selected: _type == type,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _type = type),
                ),
            ],
          ),
          const SizedBox(height: 24),
          label('Date'),
          Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
              avatar: const Icon(Icons.calendar_today_rounded, size: 16),
              label: Text(Dates.weekday(_date)),
              onPressed: _pickDate,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Text('Counts towards ${Expense.monthTitle(_date)}',
                style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
          const SizedBox(height: 24),
          label('Account (optional)'),
          TextField(
            controller: _account,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              hintText: 'e.g. ICICI, SBI, Cash in hand',
              prefixIcon: Icon(Icons.account_balance_wallet_rounded),
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (accounts.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in accounts)
                  ChoiceChip(
                    label: Text(a),
                    selected: _account.text.trim() == a,
                    onSelected: (_) => setState(() => _account.text = a),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 24),
          label('Description'),
          TextField(
            controller: _description,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'e.g. November salary',
              prefixIcon: Icon(Icons.short_text_rounded),
            ),
          ),
          const SizedBox(height: 24),
          label('Notes'),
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
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Text(_isEdit ? 'Save changes' : 'Save'),
          ),
        ),
      ),
    );
  }
}
