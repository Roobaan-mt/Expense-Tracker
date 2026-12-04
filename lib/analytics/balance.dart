import '../models/expense.dart';
import '../models/money_in.dart';
import 'analytics.dart';

/// Money in, spending and what is left for one month.
class MonthBalance {
  const MonthBalance({
    required this.month,
    required this.moneyIn,
    required this.borrowed,
    required this.spent,
  });
  final DateTime month;

  /// Everything available, borrowed money included.
  final double moneyIn;

  /// The part of [moneyIn] that was borrowed.
  final double borrowed;
  final double spent;

  /// Opening balances, income and other money that is the person's own.
  double get ownMoney => moneyIn - borrowed;

  /// Cash actually left (borrowed money counts: it can be spent).
  double get remaining => moneyIn - spent;
}

/// An offer to bring last month's remaining balance into a new month.
class CarryOver {
  const CarryOver({required this.from, required this.to, required this.remaining});

  /// First day of the month the balance comes from / goes to.
  final DateTime from;
  final DateTime to;

  /// What the records say is left in [from].
  final double remaining;
}

/// What accepting a carry-over records.
class CarryOverPlan {
  const CarryOverPlan({
    required this.opening,
    required this.untalliedSpending,
    required this.untalliedMoneyIn,
  });

  /// Opening balance for the new month (0 = none).
  final double opening;

  /// Money missing from the previous month: recorded there as an expense.
  final double untalliedSpending;

  /// Extra money found in the previous month: recorded there as money in.
  final double untalliedMoneyIn;
}

class Balances {
  static bool _sameMonth(DateTime a, DateTime month) =>
      a.year == month.year && a.month == month.month;

  static MonthBalance month(List<Expense> expenses, List<MoneyIn> moneyIn, DateTime month) {
    final m = DateTime(month.year, month.month);
    final entries = moneyIn.where((e) => _sameMonth(e.date, m));
    return MonthBalance(
      month: m,
      moneyIn: entries.fold(0, (s, e) => s + e.amount),
      borrowed: entries.where((e) => e.type == MoneyIn.borrowed).fold(0, (s, e) => s + e.amount),
      spent: expenses.where((e) => _sameMonth(e.date, m)).fold(0, (s, e) => s + e.amount),
    );
  }

  static double moneyInFor(List<MoneyIn> moneyIn, DashboardFilter filter) =>
      moneyIn.where((e) => filter.includes(e.date)).fold(0, (s, e) => s + e.amount);

  static double borrowedFor(List<MoneyIn> moneyIn, DashboardFilter filter) => moneyIn
      .where((e) => filter.includes(e.date) && e.type == MoneyIn.borrowed)
      .fold(0, (s, e) => s + e.amount);

  /// Call BEFORE adding an entry dated [date]. Returns an offer when that
  /// entry is the first one of its month and the previous month has a
  /// tracked balance (at least one money-in entry).
  static CarryOver? pending(List<Expense> expenses, List<MoneyIn> moneyIn, DateTime date) {
    final to = DateTime(date.year, date.month);
    final from = DateTime(date.year, date.month - 1);
    final monthHasEntries = expenses.any((e) => _sameMonth(e.date, to)) ||
        moneyIn.any((e) => _sameMonth(e.date, to));
    if (monthHasEntries) return null;
    if (!moneyIn.any((e) => _sameMonth(e.date, from))) return null;
    return CarryOver(from: from, to: to, remaining: month(expenses, moneyIn, from).remaining);
  }

  /// [accepted] is the amount the user confirms they really have.
  static CarryOverPlan plan(CarryOver offer, double accepted) {
    final diff = _round(accepted - offer.remaining);
    return CarryOverPlan(
      opening: accepted > 0 ? _round(accepted) : 0,
      untalliedSpending: diff < 0 ? -diff : 0,
      untalliedMoneyIn: diff > 0 ? diff : 0,
    );
  }

  static double _round(double v) => (v * 100).roundToDouble() / 100;
}
