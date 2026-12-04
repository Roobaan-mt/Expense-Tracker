import 'package:expense_tracker/analytics/analytics.dart';
import 'package:expense_tracker/analytics/balance.dart';
import 'package:expense_tracker/models/category.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/models/money_in.dart';
import 'package:expense_tracker/services/auth_service.dart';
import 'package:expense_tracker/services/demo_backend.dart';
import 'package:expense_tracker/state/controllers.dart';
import 'package:flutter_test/flutter_test.dart';

Expense ex(String id, DateTime d, double amt) =>
    Expense(id: id, date: d, amount: amt, category: 'Groceries');
MoneyIn mi(String id, DateTime d, double amt, [String type = MoneyIn.income]) =>
    MoneyIn(id: id, date: d, amount: amt, type: type);

void main() {
  final nov = [
    mi('a', DateTime(2026, 11, 1), 50000, MoneyIn.openingBalance),
    mi('b', DateTime(2026, 11, 5), 10000, MoneyIn.borrowed),
  ];
  final spent = [ex('1', DateTime(2026, 11, 10), 42000), ex('2', DateTime(2026, 11, 30), 3000)];

  test('money-in row round-trips through the sheet', () {
    final e = MoneyIn(
      id: 'm1',
      date: DateTime(2026, 11, 1),
      amount: 52500,
      type: MoneyIn.openingBalance,
      description: 'Opening balance',
      account: 'Savings',
    );
    final row = e.toRow();
    expect(row.length, MoneyIn.headers.length);
    expect(row[MoneyIn.colAmount], 52500);
    final serial = DateTime.utc(2026, 11, 1).difference(DateTime.utc(1899, 12, 30)).inDays;
    final back = MoneyIn.fromRow([...row]..[MoneyIn.colDate] = serial)!;
    expect(back.id, 'm1');
    expect(back.date, DateTime(2026, 11, 1));
    expect(back.type, MoneyIn.openingBalance);
    expect(back.account, 'Savings');
    expect(MoneyIn.fromRow(['2026-11-01', '', '', '', 5]), isNull, reason: 'no ID');
    expect(MoneyIn.fromRow(['2026-11-01', '', '', '', 5], fallbackId: 'x')!.type, MoneyIn.other);
  });

  test('month balance and period money in', () {
    final b = Balances.month(spent, nov, DateTime(2026, 11, 15));
    expect(b.moneyIn, 60000);
    expect(b.borrowed, 10000);
    expect(b.ownMoney, 50000);
    expect(b.spent, 45000);
    expect(b.remaining, 15000, reason: 'borrowed money counts as cash in hand');
    const year = DashboardFilter(period: DashboardPeriod.yearly, year: 2026, month: 1);
    expect(Balances.borrowedFor(nov, year), 10000);
    expect(Balances.month(spent, nov, DateTime(2026, 12)).borrowed, 0);
    expect(
      Balances.moneyInFor(nov,
          const DashboardFilter(period: DashboardPeriod.monthly, year: 2026, month: 12)),
      0,
    );
    expect(
      Balances.moneyInFor(nov,
          const DashboardFilter(period: DashboardPeriod.yearly, year: 2026, month: 1)),
      60000,
    );
  });

  group('carry over', () {
    test('offered only for the first entry of a month after a tracked month', () {
      final offer = Balances.pending(spent, nov, DateTime(2026, 12, 4))!;
      expect(offer.from, DateTime(2026, 11));
      expect(offer.to, DateTime(2026, 12));
      expect(offer.remaining, 15000);

      // December already has an entry.
      expect(Balances.pending([...spent, ex('3', DateTime(2026, 12, 1), 10)], nov, DateTime(2026, 12, 4)),
          isNull);
      expect(Balances.pending(spent, [...nov, mi('c', DateTime(2026, 12, 1), 5)], DateTime(2026, 12, 4)),
          isNull);
      // The previous month has no money in, so there is no balance to carry.
      expect(Balances.pending(spent, const [], DateTime(2026, 12, 4)), isNull);
      // January looks back to December of the previous year.
      expect(Balances.pending(const [], [mi('d', DateTime(2026, 12, 1), 100)], DateTime(2027, 1, 2))!.from,
          DateTime(2026, 12));
    });

    test('accepting the suggested amount records only an opening balance', () {
      final plan = Balances.plan(
          CarryOver(from: DateTime(2026, 11), to: DateTime(2026, 12), remaining: 15000), 15000);
      expect(plan.opening, 15000);
      expect(plan.untalliedSpending, 0);
      expect(plan.untalliedMoneyIn, 0);
    });

    test('a lower amount records untallied spending; a higher one, money in', () {
      final offer = CarryOver(from: DateTime(2026, 11), to: DateTime(2026, 12), remaining: 15000);
      final less = Balances.plan(offer, 14200.5);
      expect(less.opening, 14200.5);
      expect(less.untalliedSpending, 799.5);
      expect(less.untalliedMoneyIn, 0);
      final more = Balances.plan(offer, 15250);
      expect(more.untalliedSpending, 0);
      expect(more.untalliedMoneyIn, 250);
      // Overspent month, nothing actually left.
      final none = Balances.plan(
          CarryOver(from: DateTime(2026, 11), to: DateTime(2026, 12), remaining: -500), 0);
      expect(none.opening, 0);
      expect(none.untalliedMoneyIn, 500);
    });

    test('applying it makes the previous month tally with the carried amount', () async {
      final backend = DemoBackend(userEmail: 'me@x.com', userName: 'Me');
      final sheet = await backend.createSheet('Test', currency: 'INR');
      final c = SheetController(
        backend: backend,
        initial: sheet,
        user: const AppUser(email: 'me@x.com', name: 'Me'),
      );
      await c.load();
      await c.addMoneyIn(mi('a', DateTime(2026, 11, 1), 60000, MoneyIn.openingBalance));
      await c.addExpense(ex('1', DateTime(2026, 11, 10), 45000));

      final offer = c.pendingCarryOver(DateTime(2026, 12, 4))!;
      expect(offer.remaining, 15000);
      await c.applyCarryOver(offer, 14000); // 1,000 is unaccounted for

      final november = c.balanceFor(DateTime(2026, 11));
      expect(november.remaining, 14000, reason: 'untallied 1,000 recorded as spending');
      final untallied = c.expenses.singleWhere((e) => e.category == untalliedCategory);
      expect(untallied.amount, 1000);
      expect(untallied.date, DateTime(2026, 11, 30));
      final december = c.balanceFor(DateTime(2026, 12));
      expect(december.moneyIn, 14000);
      expect(c.moneyIn.first.type, MoneyIn.openingBalance);
      expect(c.pendingCarryOver(DateTime(2026, 12, 5)), isNull, reason: 'not offered twice');

      // It was saved to the backend too.
      final saved = await backend.loadSheet(sheet.id);
      expect(saved.moneyIn.length, 2);
      expect(saved.expenses.length, 2);
    });
  });
}
