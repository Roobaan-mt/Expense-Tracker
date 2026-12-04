import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../analytics/analytics.dart';
import '../core/format.dart';
import '../models/category.dart';

/// Donut of spending by category. Categories beyond the top five fold into
/// "Everything else" so the ring stays legible; a labelled legend carries
/// identity (never colour alone).
class CategoryDonut extends StatefulWidget {
  const CategoryDonut({
    super.key,
    required this.slices,
    required this.catalog,
    required this.money,
    this.onCategoryTap,
  });

  final List<Slice> slices;
  final CategoryCatalog catalog;
  final Money money;
  final ValueChanged<String>? onCategoryTap;

  @override
  State<CategoryDonut> createState() => _CategoryDonutState();
}

class _CategoryDonutState extends State<CategoryDonut> {
  int? _touched;
  static const _maxSlices = 5;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final total = widget.slices.fold<double>(0, (s, e) => s + e.amount);

    final shown = widget.slices.take(_maxSlices).toList();
    final rest = widget.slices.skip(_maxSlices).toList();
    final entries = <({String label, double amount, Color color, IconData icon})>[
      for (final s in shown)
        (
          label: s.label,
          amount: s.amount,
          color: widget.catalog.resolve(s.label).color,
          icon: widget.catalog.resolve(s.label).icon,
        ),
      if (rest.isNotEmpty)
        (
          label: 'Everything else (${rest.length})',
          amount: rest.fold<double>(0, (s, e) => s + e.amount),
          color: scheme.outline,
          icon: Icons.more_horiz_rounded,
        ),
    ];

    final touched = _touched != null && _touched! < entries.length ? entries[_touched!] : null;

    return Column(
      children: [
        SizedBox(
          height: 210,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PieChart(
                PieChartData(
                  sectionsSpace: 2,
                  centerSpaceRadius: 68,
                  startDegreeOffset: -90,
                  pieTouchData: PieTouchData(
                    touchCallback: (event, response) {
                      final i = response?.touchedSection?.touchedSectionIndex;
                      if (!event.isInterestedForInteractions) return;
                      setState(() => _touched = (i == null || i < 0) ? null : i);
                    },
                  ),
                  sections: [
                    for (var i = 0; i < entries.length; i++)
                      PieChartSectionData(
                        value: entries[i].amount,
                        color: entries[i].color,
                        radius: _touched == i ? 30 : 24,
                        showTitle: false,
                      ),
                  ],
                ),
                duration: const Duration(milliseconds: 400),
                curve: Curves.easeOutCubic,
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Column(
                  key: ValueKey(touched?.label),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(touched?.label ?? 'Total',
                        style: t.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(widget.money.compact(touched?.amount ?? total),
                        style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    if (touched != null && total > 0)
                      Text('${(touched.amount / total * 100).toStringAsFixed(1)}%',
                          style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        for (var i = 0; i < entries.length; i++)
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: i < shown.length && widget.onCategoryTap != null
                ? () => widget.onCategoryTap!(entries[i].label)
                : () => setState(() => _touched = _touched == i ? null : i),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: entries[i].color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  Icon(entries[i].icon, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(entries[i].label,
                        style: t.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  Text(
                    total == 0 ? '0%' : '${(entries[i].amount / total * 100).toStringAsFixed(0)}%',
                    style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 92,
                    child: Text(widget.money.format(entries[i].amount),
                        textAlign: TextAlign.end,
                        style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Bars comparing monthly totals. One series, so one hue; the selected
/// period is emphasised and every bar has a tooltip.
class MonthlyBars extends StatelessWidget {
  const MonthlyBars({
    super.key,
    required this.points,
    required this.money,
    this.highlight,
    this.onTap,
  });

  final List<Point> points;
  final Money money;
  final DateTime? highlight;
  final ValueChanged<DateTime>? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final maxY = Analytics.niceMax(points.map((p) => p.amount));
    final barWidth = points.length > 14 ? 8.0 : (points.length > 8 ? 12.0 : 18.0);
    final multiYear = points.isNotEmpty && points.first.date.year != points.last.date.year;

    return SizedBox(
      height: 200,
      child: BarChart(
        BarChartData(
          maxY: maxY,
          alignment: BarChartAlignment.spaceAround,
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            horizontalInterval: maxY / 4,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: scheme.outlineVariant.withValues(alpha: 0.35), strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 44,
                interval: maxY / 4,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(money.compact(v),
                      style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 28,
                getTitlesWidget: (v, meta) {
                  final i = v.toInt();
                  if (i < 0 || i >= points.length) return const SizedBox.shrink();
                  // Thin labels when there are many bars.
                  final step = points.length > 14 ? 3 : (points.length > 8 ? 2 : 1);
                  if (i % step != 0 && i != points.length - 1) return const SizedBox.shrink();
                  final d = points[i].date;
                  return SideTitleWidget(
                    meta: meta,
                    child: Text(
                      multiYear && points.length > 12 ? Dates.monthYearShort(d) : Dates.monthShort(d),
                      style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  );
                },
              ),
            ),
          ),
          barTouchData: BarTouchData(
            touchCallback: (event, response) {
              if (event is FlTapUpEvent && response?.spot != null && onTap != null) {
                onTap!(points[response!.spot!.touchedBarGroupIndex].date);
              }
            },
            touchTooltipData: BarTouchTooltipData(
              getTooltipColor: (_) => scheme.inverseSurface,
              tooltipBorderRadius: BorderRadius.circular(10),
              getTooltipItem: (group, _, rod, _) => BarTooltipItem(
                '${Dates.month(points[group.x].date)}\n',
                TextStyle(color: scheme.onInverseSurface, fontSize: 11),
                children: [
                  TextSpan(
                    text: money.format(rod.toY),
                    style: TextStyle(
                        color: scheme.onInverseSurface, fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
          barGroups: [
            for (var i = 0; i < points.length; i++)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: points[i].amount,
                    width: barWidth,
                    color: highlight == null || _sameMonth(points[i].date, highlight!)
                        ? scheme.primary
                        : scheme.primary.withValues(alpha: 0.35),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  ),
                ],
              ),
          ],
        ),
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  static bool _sameMonth(DateTime a, DateTime b) => a.year == b.year && a.month == b.month;
}

/// Spending over time with a crosshair tooltip.
class TrendLine extends StatelessWidget {
  const TrendLine({
    super.key,
    required this.points,
    required this.money,
    required this.resolution,
  });

  final List<Point> points;
  final Money money;
  final TrendResolution resolution;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    if (points.isEmpty) return const SizedBox(height: 180);
    final maxY = Analytics.niceMax(points.map((p) => p.amount));
    final n = points.length;
    final labelEvery = max(1, (n / 5).ceil());

    String label(DateTime d) =>
        resolution == TrendResolution.monthly ? Dates.monthYearShort(d) : Dates.dayShort(d);

    return SizedBox(
      height: 190,
      child: LineChart(
        LineChartData(
          minY: 0,
          maxY: maxY,
          minX: 0,
          maxX: max(1, n - 1).toDouble(),
          gridData: FlGridData(
            drawVerticalLine: false,
            horizontalInterval: maxY / 4,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: scheme.outlineVariant.withValues(alpha: 0.35), strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 44,
                interval: maxY / 4,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(money.compact(v),
                      style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 28,
                interval: 1,
                getTitlesWidget: (v, meta) {
                  final i = v.toInt();
                  if (v != i.toDouble() || i < 0 || i >= n) return const SizedBox.shrink();
                  if (i % labelEvery != 0) return const SizedBox.shrink();
                  return SideTitleWidget(
                    meta: meta,
                    child: Text(label(points[i].date),
                        style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                  );
                },
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            getTouchedSpotIndicator: (bar, idx) => idx
                .map((_) => TouchedSpotIndicatorData(
                      FlLine(color: scheme.outline, strokeWidth: 1, dashArray: [4, 4]),
                      FlDotData(
                        getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                          radius: 5,
                          color: scheme.primary,
                          strokeWidth: 2,
                          strokeColor: scheme.surfaceContainerLowest,
                        ),
                      ),
                    ))
                .toList(),
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => scheme.inverseSurface,
              tooltipBorderRadius: BorderRadius.circular(10),
              getTooltipItems: (spots) => spots
                  .map((s) => LineTooltipItem(
                        '${resolution == TrendResolution.monthly ? Dates.month(points[s.x.toInt()].date) : Dates.weekday(points[s.x.toInt()].date)}\n',
                        TextStyle(color: scheme.onInverseSurface, fontSize: 11),
                        children: [
                          TextSpan(
                            text: money.format(s.y),
                            style: TextStyle(
                                color: scheme.onInverseSurface,
                                fontWeight: FontWeight.w700,
                                fontSize: 13),
                          ),
                        ],
                      ))
                  .toList(),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [for (var i = 0; i < n; i++) FlSpot(i.toDouble(), points[i].amount)],
              isCurved: n < 60,
              curveSmoothness: 0.25,
              preventCurveOverShooting: true,
              color: scheme.primary,
              barWidth: 2,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    scheme.primary.withValues(alpha: 0.22),
                    scheme.primary.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ],
        ),
        duration: const Duration(milliseconds: 400),
      ),
    );
  }
}

/// Labelled horizontal bars — used for payment methods and "paid by".
/// Each row names its item, so a single hue suffices.
class BreakdownBars extends StatelessWidget {
  const BreakdownBars({
    super.key,
    required this.slices,
    required this.money,
    required this.leading,
  });

  final List<Slice> slices;
  final Money money;
  final Widget Function(String label) leading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final total = slices.fold<double>(0, (s, e) => s + e.amount);
    final top = slices.isEmpty ? 1.0 : slices.first.amount;
    return Column(
      children: [
        for (final s in slices)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                leading(s.label),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                          child: Text(s.label,
                              style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                        ),
                        Text(money.format(s.amount),
                            style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                      ]),
                      const SizedBox(height: 6),
                      Row(children: [
                        Expanded(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: top == 0 ? 0 : s.amount / top),
                            duration: const Duration(milliseconds: 600),
                            curve: Curves.easeOutCubic,
                            builder: (_, v, _) => ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: v,
                                minHeight: 8,
                                color: scheme.primary,
                                backgroundColor: scheme.surfaceContainerHigh,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 72,
                          child: Text(
                            '${total == 0 ? 0 : (s.amount / total * 100).toStringAsFixed(0)}% · ${s.count}',
                            textAlign: TextAlign.end,
                            style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ]),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
