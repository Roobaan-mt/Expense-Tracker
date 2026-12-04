import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../models/expense.dart';
import '../models/sheet_models.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';
import 'expense_form_screen.dart';

void openExpense(BuildContext context, Expense e) {
  final sheet = context.read<SheetController>();
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => ChangeNotifierProvider.value(
      value: sheet,
      child: ExpenseDetailsScreen(expenseId: e.id, fallback: e),
    ),
  ));
}

class ExpenseDetailsScreen extends StatelessWidget {
  const ExpenseDetailsScreen({super.key, required this.expenseId, required this.fallback});
  final String expenseId;
  final Expense fallback;

  @override
  Widget build(BuildContext context) {
    final sheet = context.watch<SheetController>();
    final e = sheet.byId(expenseId) ?? fallback;
    final cat = sheet.categories.resolve(e.category);
    final money = Money(sheet.meta.currency);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        actions: [
          if (sheet.canEdit) ...[
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_rounded),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ChangeNotifierProvider.value(
                  value: sheet,
                  child: ExpenseFormScreen(expense: e),
                ),
              )),
            ),
            IconButton(
              tooltip: 'Delete',
              icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
              onPressed: () => _delete(context, sheet, e),
            ),
          ],
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Center(child: Hero(tag: 'cat-${e.id}', child: CategoryAvatar(cat, size: 72))),
          const SizedBox(height: 16),
          Center(
            child: Text(money.format(e.amount),
                style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              e.description.isNotEmpty ? e.description : e.category,
              style: t.titleMedium?.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 28),
          Card(
            child: Column(children: [
              _Row(icon: Icons.calendar_today_rounded, label: 'Date', value: Dates.weekday(e.date)),
              _Row(icon: cat.icon, label: 'Category', value: cat.name, iconColor: cat.color),
              _Row(
                icon: PaymentMethods.icon(e.paymentMethod),
                label: 'Payment method',
                value: e.paymentMethod,
              ),
              _Row(
                icon: Icons.person_rounded,
                label: 'Paid by',
                value: e.paidBy.isEmpty ? '—' : e.paidBy,
              ),
              _Row(icon: Icons.folder_rounded, label: 'Monthly section', value: e.monthKey),
              if (e.notes.isNotEmpty)
                _Row(icon: Icons.notes_rounded, label: 'Notes', value: e.notes, multiline: true),
            ]),
          ),
          const SizedBox(height: 16),
          Text(
            [
              if (e.createdBy.isNotEmpty) 'Added by ${e.createdBy}',
              'on ${Dates.day(e.createdAt)}',
              if (e.updatedAt.difference(e.createdAt).inMinutes > 1)
                '· edited ${Dates.ago(e.updatedAt)}',
            ].join(' '),
            textAlign: TextAlign.center,
            style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Future<void> _delete(BuildContext context, SheetController sheet, Expense e) async {
    final yes = await confirm(
      context,
      title: 'Delete expense?',
      message: 'This removes it from the spreadsheet for everyone.',
      action: 'Delete',
      destructive: true,
    );
    if (!yes || !context.mounted) return;
    final nav = Navigator.of(context);
    final ok = await withProgress(context, () async {
      await sheet.deleteExpense(e);
      return true;
    }, error: null);
    if (ok == true) {
      nav.pop();
      if (context.mounted) showSnack(context, 'Expense deleted');
    }
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    required this.value,
    this.iconColor,
    this.multiline = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color? iconColor;
  final bool multiline;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Icon(icon, color: iconColor ?? scheme.onSurfaceVariant),
      title: Text(label, style: t.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
      subtitle: Text(value,
          style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface),
          maxLines: multiline ? null : 2),
    );
  }
}
