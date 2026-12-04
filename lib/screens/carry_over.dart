import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../analytics/balance.dart';
import '../core/format.dart';
import '../models/expense.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';

/// Asks whether to bring last month's remaining balance into the new month.
/// The amount can be corrected; any difference is recorded in the previous
/// month as "Untallied" so that month still adds up.
Future<void> offerCarryOver(BuildContext context, SheetController sheet, CarryOver offer) async {
  final money = Money(sheet.meta.currency);
  final from = Expense.monthTitle(offer.from);
  final to = Expense.monthTitle(offer.to);
  final balance = sheet.balanceFor(offer.from);
  final suggested = offer.remaining > 0 ? offer.remaining : 0.0;
  final controller = TextEditingController(
    text: suggested == suggested.roundToDouble()
        ? suggested.toStringAsFixed(0)
        : suggested.toStringAsFixed(2),
  );

  final accepted = await showDialog<double>(
    context: context,
    barrierDismissible: false,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) {
        final t = Theme.of(c).textTheme;
        final scheme = Theme.of(c).colorScheme;
        final value = double.tryParse(controller.text.replaceAll(',', '').trim());
        final plan = value == null ? null : Balances.plan(offer, value);
        String? note;
        if (plan != null && plan.untalliedSpending > 0) {
          note = '${money.format(plan.untalliedSpending)} less than your records show. '
              'It will be saved in $from as an "Untallied" expense.';
        } else if (plan != null && plan.untalliedMoneyIn > 0) {
          note = '${money.format(plan.untalliedMoneyIn)} more than your records show. '
              'It will be saved in $from as "Untallied" money in.';
        }
        return AlertDialog(
          scrollable: true,
          icon: Icon(Icons.swap_horiz_rounded, color: scheme.primary, size: 32),
          title: Text('Carry over from $from?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'This is the first entry for $to. Your records for $from show:',
                style: t.bodyMedium,
              ),
              const SizedBox(height: 12),
              _line(c, 'Own money', money.format(balance.ownMoney)),
              if (balance.borrowed > 0) _line(c, 'Borrowed', '+ ${money.format(balance.borrowed)}'),
              _line(c, 'Spent', '− ${money.format(balance.spent)}'),
              const Divider(height: 16),
              _line(c, 'Remaining', money.format(offer.remaining), bold: true),
              const SizedBox(height: 16),
              Text('Amount to carry over to $to', style: t.labelLarge),
              const SizedBox(height: 8),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d*[.,]?\d{0,2}')),
                ],
                decoration: InputDecoration(
                  prefixText: '${money.symbol} ',
                  helperText: 'Change it if what you actually have is different.',
                  helperMaxLines: 2,
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (note != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.info_outline_rounded, size: 18, color: scheme.onTertiaryContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(note,
                          style: t.bodySmall?.copyWith(color: scheme.onTertiaryContainer)),
                    ),
                  ]),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Not now')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
              onPressed: value == null ? null : () => Navigator.pop(c, value),
              child: const Text('Carry over'),
            ),
          ],
        );
      },
    ),
  );
  if (accepted == null || !context.mounted) return;
  final ok = await withProgress(context, () async {
    await sheet.applyCarryOver(offer, accepted);
    return true;
  });
  if (ok == true && context.mounted) {
    showSnack(context, 'Carried ${money.format(accepted)} over to $to');
  }
}

Widget _line(BuildContext context, String label, String value, {bool bold = false}) {
  final style = Theme.of(context)
      .textTheme
      .bodyMedium
      ?.copyWith(fontWeight: bold ? FontWeight.w700 : FontWeight.w400);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(children: [
      Expanded(child: Text(label, style: style)),
      Text(value, style: style),
    ]),
  );
}
