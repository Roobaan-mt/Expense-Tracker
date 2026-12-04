import 'dart:math';

import '../models/expense.dart';

enum DashboardPeriod { monthly, yearly, allTime }

class DashboardFilter {
  const DashboardFilter({required this.period, required this.year, required this.month});

  factory DashboardFilter.initial([DateTime? now]) {
    final n = now ?? DateTime.now();
    return DashboardFilter(period: DashboardPeriod.monthly, year: n.year, month: n.month);
  }

  final DashboardPeriod period;
  final int year;
  final int month;

  DashboardFilter copyWith({DashboardPeriod? period, int? year, int? month}) => DashboardFilter(
        period: period ?? this.period,
        year: year ?? this.year,
        month: month ?? this.month,
      );

  bool includes(DateTime d) => switch (period) {
        DashboardPeriod.monthly => d.year == year && d.month == month,
        DashboardPeriod.yearly => d.year == year,
        DashboardPeriod.allTime => true,
      };

  /// The equivalent previous period, for "vs last month/year" comparisons.
  DashboardFilter? get previous => switch (period) {
        DashboardPeriod.monthly => DashboardFilter(
            period: period,
            year: month == 1 ? year - 1 : year,
            month: month == 1 ? 12 : month - 1,
          ),
        DashboardPeriod.yearly => copyWith(year: year - 1),
        DashboardPeriod.allTime => null,
      };
}

class Slice {
  const Slice(this.label, this.amount, this.count);
  final String label;
  final double amount;
  final int count;
}

class Point {
  const Point(this.date, this.amount);
  final DateTime date;
  final double amount;
}

enum TrendResolution { daily, monthly }

/// All dashboard numbers for one filter. Pure and synchronous, so it is
/// cheap to recompute whenever data or the filter changes.
class Analytics {
  Analytics._({
    required this.filter,
    required this.expenses,
    required this.total,
    required this.average,
    required this.highest,
    required this.byCategory,
    required this.byPaymentMethod,
    required this.byPaidBy,
    required this.bySubcategory,
    required this.monthly,
    required this.trend,
    required this.trendResolution,
    required this.previousTotal,
  });

  final DashboardFilter filter;
  final List<Expense> expenses;
  final double total;
  final double average;
  final Expense? highest;
  final List<Slice> byCategory;
  final List<Slice> byPaymentMethod;
  final List<Slice> byPaidBy;

  /// Spending by "Category › Subcategory" (expenses without one are left out).
  final List<Slice> bySubcategory;
  final List<Point> monthly;
  final List<Point> trend;
  final TrendResolution trendResolution;
  final double? previousTotal;

  int get count => expenses.length;
  Slice? get topCategory => byCategory.isEmpty ? null : byCategory.first;
  List<Expense> get recent => expenses.take(5).toList();

  /// Percentage change vs the previous period, or null if not comparable.
  double? get changeVsPrevious {
    final p = previousTotal;
    if (p == null || p == 0) return null;
    return (total - p) / p * 100;
  }

  static Analytics compute(List<Expense> all, DashboardFilter filter, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final list = all.where((e) => filter.includes(e.date)).toList()
      ..sort((a, b) {
        final c = b.date.compareTo(a.date);
        return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
      });
    final total = list.fold<double>(0, (s, e) => s + e.amount);
    Expense? highest;
    for (final e in list) {
      if (highest == null || e.amount > highest.amount) highest = e;
    }

    final prev = filter.previous;
    final previousTotal = prev == null
        ? null
        : all.where((e) => prev.includes(e.date)).fold<double>(0, (s, e) => s + e.amount);

    return Analytics._(
      filter: filter,
      expenses: list,
      total: total,
      average: list.isEmpty ? 0 : total / list.length,
      highest: highest,
      byCategory: _group(list, (e) => e.category),
      byPaymentMethod: _group(list, (e) => e.paymentMethod),
      byPaidBy: _group(list, (e) => e.paidBy.isEmpty ? 'Unknown' : e.paidBy),
      bySubcategory:
          _group(list.where((e) => e.subcategory.isNotEmpty).toList(), (e) => e.categoryPath),
      monthly: _monthly(all, filter, today),
      trend: _trend(all, list, filter, today),
      trendResolution:
          filter.period == DashboardPeriod.allTime ? TrendResolution.monthly : TrendResolution.daily,
      previousTotal: previousTotal,
    );
  }

  static List<Slice> _group(List<Expense> list, String Function(Expense) key) {
    final amounts = <String, double>{};
    final counts = <String, int>{};
    for (final e in list) {
      final k = key(e);
      amounts[k] = (amounts[k] ?? 0) + e.amount;
      counts[k] = (counts[k] ?? 0) + 1;
    }
    return amounts.entries.map((e) => Slice(e.key, e.value, counts[e.key]!)).toList()
      ..sort((a, b) => b.amount.compareTo(a.amount));
  }

  static Map<DateTime, double> _byMonth(Iterable<Expense> list) {
    final map = <DateTime, double>{};
    for (final e in list) {
      final k = DateTime(e.date.year, e.date.month);
      map[k] = (map[k] ?? 0) + e.amount;
    }
    return map;
  }

  /// Bars for the monthly comparison chart.
  static List<Point> _monthly(List<Expense> all, DashboardFilter f, DateTime today) {
    final totals = _byMonth(all);
    switch (f.period) {
      case DashboardPeriod.monthly:
        // The selected month and the five before it.
        return [
          for (var i = 5; i >= 0; i--)
            () {
              final d = DateTime(f.year, f.month - i);
              return Point(d, totals[d] ?? 0);
            }(),
        ];
      case DashboardPeriod.yearly:
        return [
          for (var m = 1; m <= 12; m++) Point(DateTime(f.year, m), totals[DateTime(f.year, m)] ?? 0),
        ];
      case DashboardPeriod.allTime:
        if (totals.isEmpty) return [];
        final keys = totals.keys.toList()..sort();
        var start = keys.first;
        final end = keys.last;
        // Keep the chart readable: at most the latest 24 months.
        final monthsSpan = (end.year - start.year) * 12 + end.month - start.month;
        if (monthsSpan > 23) start = DateTime(end.year, end.month - 23);
        final points = <Point>[];
        for (var d = start; !d.isAfter(end); d = DateTime(d.year, d.month + 1)) {
          points.add(Point(d, totals[d] ?? 0));
        }
        return points;
    }
  }

  static List<Point> _trend(
      List<Expense> all, List<Expense> filtered, DashboardFilter f, DateTime today) {
    if (f.period == DashboardPeriod.allTime) return _monthly(all, f, today);
    final daily = <DateTime, double>{};
    for (final e in filtered) {
      daily[e.date] = (daily[e.date] ?? 0) + e.amount;
    }
    late DateTime start;
    late DateTime end;
    if (f.period == DashboardPeriod.monthly) {
      start = DateTime(f.year, f.month, 1);
      end = DateTime(f.year, f.month + 1, 0);
    } else {
      start = DateTime(f.year, 1, 1);
      end = DateTime(f.year, 12, 31);
    }
    // Don't draw empty future days for the current period.
    final todayDate = DateTime(today.year, today.month, today.day);
    if (end.isAfter(todayDate) && !start.isAfter(todayDate)) end = todayDate;
    final lastExpense = filtered.isEmpty ? null : filtered.map((e) => e.date).reduce(_maxDate);
    if (lastExpense != null && lastExpense.isAfter(end)) end = lastExpense;

    final points = <Point>[];
    for (var d = start; !d.isAfter(end); d = DateTime(d.year, d.month, d.day + 1)) {
      points.add(Point(d, daily[d] ?? 0));
    }
    return points;
  }

  static DateTime _maxDate(DateTime a, DateTime b) => a.isAfter(b) ? a : b;

  /// Years that have data, plus the current year; newest first.
  static List<int> availableYears(List<Expense> all, [DateTime? now]) {
    final years = {...all.map((e) => e.date.year), (now ?? DateTime.now()).year}.toList()
      ..sort((a, b) => b.compareTo(a));
    return years;
  }

  /// Months that have data, plus the current month; newest first.
  static List<DateTime> availableMonths(List<Expense> all, [DateTime? now]) {
    final n = now ?? DateTime.now();
    final set = {...all.map((e) => DateTime(e.date.year, e.date.month)), DateTime(n.year, n.month)};
    return set.toList()..sort((a, b) => b.compareTo(a));
  }

  static double niceMax(Iterable<double> values) {
    final m = values.fold<double>(0, max);
    if (m <= 0) return 100;
    final mag = pow(10, (log(m) / ln10).floor()).toDouble();
    final n = m / mag;
    final nice = n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10;
    return nice * mag;
  }
}
