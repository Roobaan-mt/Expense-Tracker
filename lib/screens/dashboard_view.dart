import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../analytics/analytics.dart';
import '../core/format.dart';
import '../models/sheet_models.dart';
import '../state/controllers.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import 'expense_details_screen.dart';
import 'money_in_view.dart';

class DashboardView extends StatelessWidget {
  const DashboardView({super.key, required this.onCategoryTap});
  final ValueChanged<String> onCategoryTap;

  @override
  Widget build(BuildContext context) {
    final sheet = context.watch<SheetController>();
    final a = sheet.analytics;
    final money = Money(sheet.meta.currency);
    final f = sheet.filter;
    final scheme = Theme.of(context).colorScheme;

    final periodName = switch (f.period) {
      DashboardPeriod.monthly => 'this month',
      DashboardPeriod.yearly => 'this year',
      DashboardPeriod.allTime => 'yet',
    };

    return RefreshIndicator(
      onRefresh: sheet.load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
        children: [
          _FilterBar(sheet: sheet),
          const SizedBox(height: 16),
          FadeSlideIn(
            child: _HeroCard(
              analytics: a,
              money: money,
              // Only when money in is recorded for the period.
              remaining: sheet.periodMoneyIn == 0 ? null : sheet.periodMoneyIn - a.total,
            ),
          ),
          const SizedBox(height: 12),
          FadeSlideIn(
            index: 1,
            child: Row(children: [
              Expanded(
                child: _StatTile(
                  icon: Icons.receipt_rounded,
                  label: 'Transactions',
                  value: '${a.count}',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatTile(
                  icon: Icons.functions_rounded,
                  label: 'Average',
                  value: money.format(a.average.roundToDouble()),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          FadeSlideIn(
            index: 2,
            child: Row(children: [
              Expanded(
                child: _StatTile(
                  icon: Icons.arrow_upward_rounded,
                  label: 'Highest',
                  value: a.highest == null ? '—' : money.format(a.highest!.amount),
                  caption: a.highest?.title,
                  onTap: a.highest == null ? null : () => openExpense(context, a.highest!),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatTile(
                  icon: a.topCategory == null
                      ? Icons.category_rounded
                      : sheet.categories.resolve(a.topCategory!.label).icon,
                  iconColor: a.topCategory == null
                      ? null
                      : sheet.categories.resolve(a.topCategory!.label).color,
                  label: 'Top category',
                  value: a.topCategory?.label ?? '—',
                  caption: a.topCategory == null ? null : money.format(a.topCategory!.amount),
                  onTap: a.topCategory == null ? null : () => onCategoryTap(a.topCategory!.label),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          FadeSlideIn(
            index: 3,
            child: SectionCard(
              title: 'Balance',
              child: sheet.periodMoneyIn == 0
                  ? Text(
                      sheet.canEdit
                          ? 'No money in recorded for this period. Add opening balances or '
                              'income under "Money in" to see what is left.'
                          : 'No money in recorded for this period.',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    )
                  : BalanceRow(
                      moneyIn: sheet.periodMoneyIn,
                      borrowed: sheet.periodBorrowed,
                      spent: a.total,
                      money: money,
                    ),
            ),
          ),
          const SizedBox(height: 16),
          if (a.count == 0)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: EmptyState(
                icon: Icons.insights_rounded,
                title: 'No expenses $periodName',
                message: sheet.canEdit
                    ? 'Add an expense and your charts will appear here.'
                    : 'Charts will appear once expenses are added.',
              ),
            )
          else ...[
            FadeSlideIn(
              index: 3,
              child: SectionCard(
                title: 'Spending by category',
                child: CategoryDonut(
                  slices: a.byCategory,
                  catalog: sheet.categories,
                  money: money,
                  onCategoryTap: onCategoryTap,
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (a.bySubcategory.isNotEmpty) ...[
              FadeSlideIn(
                index: 4,
                child: SectionCard(
                  title: 'Top subcategories',
                  child: BreakdownBars(
                    slices: a.bySubcategory.take(8).toList(),
                    money: money,
                    leading: (label) => CategoryAvatar(
                      sheet.categories.resolve(label.split(' › ').first),
                      size: 36,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            FadeSlideIn(
              index: 4,
              child: SectionCard(
                title: f.period == DashboardPeriod.yearly
                    ? 'Months of ${f.year}'
                    : f.period == DashboardPeriod.monthly
                        ? 'Last 6 months'
                        : 'Monthly comparison',
                child: MonthlyBars(
                  points: a.monthly,
                  money: money,
                  highlight: f.period == DashboardPeriod.monthly ? DateTime(f.year, f.month) : null,
                  onTap: (d) => sheet.filter = DashboardFilter(
                    period: DashboardPeriod.monthly,
                    year: d.year,
                    month: d.month,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              index: 5,
              child: SectionCard(
                title: a.trendResolution == TrendResolution.daily
                    ? 'Daily spending'
                    : 'Spending over time',
                child: TrendLine(points: a.trend, money: money, resolution: a.trendResolution),
              ),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              index: 6,
              child: SectionCard(
                title: 'Payment methods',
                child: BreakdownBars(
                  slices: a.byPaymentMethod,
                  money: money,
                  leading: (m) => _IconBox(
                    icon: PaymentMethods.icon(m),
                    color: PaymentMethods.color(m),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              index: 7,
              child: SectionCard(
                title: 'Paid by',
                child: BreakdownBars(
                  slices: a.byPaidBy,
                  money: money,
                  leading: (p) => UserAvatar(name: p, radius: 18),
                ),
              ),
            ),
            const SizedBox(height: 12),
            FadeSlideIn(
              index: 8,
              child: SectionCard(
                title: 'Recent transactions',
                padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
                child: Column(
                  children: [
                    for (final e in a.recent)
                      ExpenseTile(
                        expense: e,
                        category: sheet.categories.resolve(e.category),
                        money: money,
                        onTap: () => openExpense(context, e),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Center(
            child: Text(
              'Synced with Google Sheets',
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.sheet});
  final SheetController sheet;

  @override
  Widget build(BuildContext context) {
    final f = sheet.filter;
    final t = Theme.of(context).textTheme;
    final months = Analytics.availableMonths(sheet.expenses);
    final years = Analytics.availableYears(sheet.expenses);

    String label() => switch (f.period) {
          DashboardPeriod.monthly => Dates.month(DateTime(f.year, f.month)),
          DashboardPeriod.yearly => '${f.year}',
          DashboardPeriod.allTime => 'All time',
        };

    void step(int delta) {
      if (f.period == DashboardPeriod.monthly) {
        final d = DateTime(f.year, f.month + delta);
        sheet.filter = f.copyWith(year: d.year, month: d.month);
      } else {
        sheet.filter = f.copyWith(year: f.year + delta);
      }
    }

    Future<void> pick() async {
      final isMonthly = f.period == DashboardPeriod.monthly;
      final picked = await showModalBottomSheet<DateTime>(
        context: context,
        builder: (c) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.6),
            child: ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(isMonthly ? 'Choose month' : 'Choose year',
                      style: Theme.of(c).textTheme.titleMedium),
                ),
                if (isMonthly)
                  for (final m in months)
                    ListTile(
                      title: Text(Dates.month(m)),
                      trailing: m.year == f.year && m.month == f.month
                          ? const Icon(Icons.check_rounded)
                          : null,
                      onTap: () => Navigator.pop(c, m),
                    )
                else
                  for (final y in years)
                    ListTile(
                      title: Text('$y'),
                      trailing: y == f.year ? const Icon(Icons.check_rounded) : null,
                      onTap: () => Navigator.pop(c, DateTime(y)),
                    ),
              ],
            ),
          ),
        ),
      );
      if (picked != null) {
        sheet.filter = f.copyWith(year: picked.year, month: isMonthly ? picked.month : f.month);
      }
    }

    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<DashboardPeriod>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: DashboardPeriod.monthly, label: Text('Monthly')),
              ButtonSegment(value: DashboardPeriod.yearly, label: Text('Yearly')),
              ButtonSegment(value: DashboardPeriod.allTime, label: Text('All time')),
            ],
            selected: {f.period},
            onSelectionChanged: (s) => sheet.filter = f.copyWith(period: s.first),
          ),
        ),
        if (f.period != DashboardPeriod.allTime) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              IconButton(
                onPressed: () => step(-1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: TextButton.icon(
                  onPressed: pick,
                  icon: const Icon(Icons.calendar_month_rounded, size: 18),
                  label: Text(label(), style: t.titleMedium),
                ),
              ),
              IconButton(
                onPressed: () => step(1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.analytics, required this.money, this.remaining});
  final Analytics analytics;
  final Money money;

  /// Money in minus spent for the period; null when no money in is recorded.
  final double? remaining;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final change = analytics.changeVsPrevious;
    final f = analytics.filter;
    final title = switch (f.period) {
      DashboardPeriod.monthly => 'Spent in ${Dates.month(DateTime(f.year, f.month))}',
      DashboardPeriod.yearly => 'Spent in ${f.year}',
      DashboardPeriod.allTime => 'Total spent, all time',
    };
    final vs = f.period == DashboardPeriod.monthly ? 'last month' : 'last year';

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF4F46E5), Color(0xFF7C3AED), Color(0xFFDB2777)],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4F46E5).withValues(alpha: 0.3),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: t.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: 0.85))),
          const SizedBox(height: 8),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: analytics.total),
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeOutCubic,
            builder: (_, v, _) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                money.format(v),
                style: t.headlineLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 36,
                ),
              ),
            ),
          ),
          if (remaining != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(children: [
                Icon(
                  remaining! < 0
                      ? Icons.warning_amber_rounded
                      : Icons.account_balance_wallet_rounded,
                  size: 18,
                  color: Colors.white,
                ),
                const SizedBox(width: 8),
                Text(remaining! < 0 ? 'Overspent' : 'Remaining balance',
                    style: t.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: 0.9))),
                const SizedBox(width: 8),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      money.format(remaining!.abs()),
                      style: t.titleMedium
                          ?.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ]),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _Pill(
                icon: Icons.receipt_long_rounded,
                text: '${analytics.count} transaction${analytics.count == 1 ? '' : 's'}',
              ),
              if (change != null)
                _Pill(
                  icon: change >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded,
                  text: '${change >= 0 ? '+' : ''}${change.toStringAsFixed(0)}% vs $vs',
                )
              else if (analytics.previousTotal == 0 && f.period != DashboardPeriod.allTime)
                _Pill(icon: Icons.history_rounded, text: 'Nothing spent $vs'),
            ],
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: Colors.white),
        const SizedBox(width: 6),
        Text(text,
            style: Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
    this.caption,
    this.iconColor,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? caption;
  final Color? iconColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                _IconBox(icon: icon, color: iconColor ?? scheme.primary, size: 30),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(label,
                      style: t.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
              ]),
              const SizedBox(height: 10),
              Text(value,
                  style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              Text(caption ?? ' ',
                  style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }
}

class _IconBox extends StatelessWidget {
  const _IconBox({required this.icon, required this.color, this.size = 36});
  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.22 : 0.13),
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(icon, size: size * 0.55, color: color),
    );
  }
}
