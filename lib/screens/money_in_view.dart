import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../models/money_in.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';
import 'money_in_form_screen.dart';

void openMoneyInForm(BuildContext context, {MoneyIn? entry}) {
  final sheet = context.read<SheetController>();
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => ChangeNotifierProvider.value(
      value: sheet,
      child: MoneyInFormScreen(entry: entry),
    ),
  ));
}

/// Money available each month, compared with what was spent.
class MoneyInView extends StatelessWidget {
  const MoneyInView({super.key});

  @override
  Widget build(BuildContext context) {
    final sheet = context.watch<SheetController>();
    final money = Money(sheet.meta.currency);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    if (sheet.moneyIn.isEmpty) {
      return RefreshIndicator(
        onRefresh: sheet.load,
        child: LayoutBuilder(
          builder: (_, c) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: SizedBox(
              height: c.maxHeight,
              child: EmptyState(
                icon: Icons.account_balance_wallet_rounded,
                title: 'No money in yet',
                message: sheet.canEdit
                    ? 'Add your opening balances, salary or borrowed money to see how '
                        'much is left after spending each month.'
                    : 'Balances and income added by collaborators will show up here.',
              ),
            ),
          ),
        ),
      );
    }

    // Months that have money in, newest first.
    final months = {for (final e in sheet.moneyIn) DateTime(e.date.year, e.date.month)}.toList()
      ..sort((a, b) => b.compareTo(a));

    return RefreshIndicator(
      onRefresh: sheet.load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
        children: [
          for (final m in months) ...[
            _MonthCard(month: m, sheet: sheet, money: money),
            for (final e in sheet.moneyIn.where((e) => e.date.year == m.year && e.date.month == m.month))
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(MoneyIn.icon(e.type), color: scheme.onSecondaryContainer, size: 22),
                ),
                title: Text(e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                subtitle: Text(
                  [
                    if (e.description.isNotEmpty) e.type,
                    if (e.account.isNotEmpty) e.account,
                    Dates.dayShort(e.date),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Text('+ ${money.format(e.amount)}',
                    style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                onTap: sheet.canEdit ? () => openMoneyInForm(context, entry: e) : null,
              ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _MonthCard extends StatelessWidget {
  const _MonthCard({required this.month, required this.sheet, required this.money});
  final DateTime month;
  final SheetController sheet;
  final Money money;

  @override
  Widget build(BuildContext context) {
    final b = sheet.balanceFor(month);
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(Dates.month(month), style: t.titleMedium),
          const SizedBox(height: 12),
          BalanceRow(moneyIn: b.moneyIn, borrowed: b.borrowed, spent: b.spent, money: money),
        ]),
      ),
    );
  }
}

/// Own money · Borrowed · Spent · Remaining, in a two-by-two grid.
class BalanceRow extends StatelessWidget {
  const BalanceRow({
    super.key,
    required this.moneyIn,
    required this.borrowed,
    required this.spent,
    required this.money,
  });

  /// Everything available, borrowed money included.
  final double moneyIn;
  final double borrowed;
  final double spent;
  final Money money;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final remaining = moneyIn - spent;
    Widget cell(String label, String value, {Color? color}) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value,
                  style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: color)),
            ),
          ]),
        );
    return Column(children: [
      Row(children: [
        cell('Own money', money.format(moneyIn - borrowed)),
        const SizedBox(width: 12),
        cell('Borrowed', money.format(borrowed)),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        cell('Spent', money.format(spent)),
        const SizedBox(width: 12),
        cell(
          remaining < 0 ? 'Overspent' : 'Remaining',
          money.format(remaining.abs()),
          color: remaining < 0 ? scheme.error : null,
        ),
      ]),
    ]);
  }
}
