import 'package:flutter/painting.dart' show Color;
import 'package:expense_tracker/analytics/analytics.dart';
import 'package:expense_tracker/models/category.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/backend.dart';
import 'package:expense_tracker/services/demo_backend.dart';
import 'package:flutter_test/flutter_test.dart';

Expense e(String id, DateTime d, double amt,
        {String cat = 'Groceries', String method = 'UPI', String paidBy = 'A'}) =>
    Expense(id: id, date: d, amount: amt, category: cat, paymentMethod: method, paidBy: paidBy);

void main() {
  group('Expense', () {
    test('month key routes by expense date, not today', () {
      expect(e('1', DateTime(2025, 3, 14), 10).monthKey, 'March 2025');
      expect(Expense.parseMonthTitle('March 2025'), DateTime(2025, 3));
      expect(Expense.parseMonthTitle('Dashboard'), isNull);
      expect(Expense.parseMonthTitle('_Meta'), isNull);
    });

    test('round-trips through a sheet row (v2 layout)', () {
      final x = Expense(
        id: 'abc',
        date: DateTime(2026, 2, 28),
        amount: 1234.5,
        category: 'Food and Dining',
        description: '=HYPERLINK("x")',
        paidBy: 'Priya',
        paymentMethod: 'Credit Card',
        notes: 'n',
      );
      final row = x.toRow();
      expect(row.length, Expense.headers.length);
      expect(row[Expense.colDate], '2026-02-28');
      expect(row[Expense.colAmount], 1234.5);
      expect(row[Expense.colId], 'abc');
      expect(row[Expense.colDescription], "'=HYPERLINK(\"x\")",
          reason: 'formula injection is neutralised');

      // Sheets returns dates as serial numbers with SERIAL_NUMBER rendering.
      final serial = DateTime.utc(2026, 2, 28).difference(DateTime.utc(1899, 12, 30)).inDays;
      final read = [...row]..[Expense.colDate] = serial;
      final parsed = Expense.fromRow(read)!;
      expect(parsed.id, 'abc');
      expect(parsed.date, DateTime(2026, 2, 28));
      expect(parsed.amount, 1234.5);
      expect(parsed.category, 'Food and Dining');
      expect(parsed.paymentMethod, 'Credit Card');
      expect(parsed.paidBy, 'Priya');
    });

    test('reads rows of the original layout', () {
      final e = Expense.fromLegacyRow(
          ['id1', '2026-11-30', 2000, 'Investments', 'Mutual fund', 'Roo', 'UPI', 'note'])!;
      expect(e.id, 'id1');
      expect(e.amount, 2000);
      expect(e.category, 'Investments');
      expect(e.description, 'Mutual fund');
      expect(e.paymentMethod, 'UPI');
      expect(Expense.fromLegacyRow(['', '2026-11-30', 5], fallbackId: 'f')!.id, 'f');
    });

    test('ignores blank or broken rows', () {
      expect(Expense.fromRow([]), isNull);
      expect(Expense.fromRow(['2025-01-02', 'x', 'Food', 10]), isNull, reason: 'no ID');
      expect(Expense.fromRow(['not a date', '', '', 10, '', '', '', 'id']), isNull);
      expect(Expense.fromRow(['2025-01-02', '', '', 'abc', '', '', '', 'id']), isNull);
      expect(Expense.fromRow(['2025-01-02', '', '', '₹1,200', '', '', '', 'id'])!.amount, 1200);
      expect(Expense.fromRow(['2025-01-02', '', '', 5], fallbackId: 'new')!.id, 'new');
    });
  });

  group('Analytics', () {
    final now = DateTime(2026, 3, 20);
    final data = [
      e('1', DateTime(2026, 3, 1), 100, cat: 'Rent', method: 'Bank Transfer', paidBy: 'A'),
      e('2', DateTime(2026, 3, 5), 50, cat: 'Groceries', paidBy: 'B'),
      e('3', DateTime(2026, 3, 5), 25, cat: 'Groceries', paidBy: 'B'),
      e('4', DateTime(2026, 2, 10), 200, cat: 'Travel'),
      e('5', DateTime(2025, 12, 31), 75, cat: 'Gifts'),
    ];

    test('monthly filter', () {
      final a = Analytics.compute(data,
          const DashboardFilter(period: DashboardPeriod.monthly, year: 2026, month: 3), now: now);
      expect(a.total, 175);
      expect(a.count, 3);
      expect(a.average, closeTo(58.33, 0.01));
      expect(a.highest!.id, '1');
      expect(a.topCategory!.label, 'Rent');
      expect(a.byCategory.map((s) => s.label), ['Rent', 'Groceries']);
      expect(a.byPaidBy.first.label, 'A');
      expect(a.previousTotal, 200);
      expect(a.changeVsPrevious, closeTo(-12.5, 0.001));
      expect(a.monthly.length, 6);
      expect(a.monthly.last.amount, 175);
      // Daily trend stops at "today" for the current month.
      expect(a.trend.length, 20);
      expect(a.trend[4].amount, 75);
    });

    test('yearly and all time', () {
      final y = Analytics.compute(data,
          const DashboardFilter(period: DashboardPeriod.yearly, year: 2026, month: 1), now: now);
      expect(y.total, 375);
      expect(y.monthly.length, 12);
      expect(y.previousTotal, 75);

      final all = Analytics.compute(data,
          const DashboardFilter(period: DashboardPeriod.allTime, year: 2026, month: 1), now: now);
      expect(all.total, 450);
      expect(all.changeVsPrevious, isNull);
      expect(all.monthly.first.date, DateTime(2025, 12));
      expect(all.monthly.length, 4);
    });

    test('available periods include data and current', () {
      expect(Analytics.availableYears(data, now), [2026, 2025]);
      expect(Analytics.availableMonths(data, now).first, DateTime(2026, 3));
    });
  });

  test('parses sheet links and IDs', () {
    const id = '1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789';
    expect(ExpenseBackend.parseSheetId('https://docs.google.com/spreadsheets/d/$id/edit#gid=0'), id);
    expect(ExpenseBackend.parseSheetId(id), id);
    expect(ExpenseBackend.parseSheetId('https://drive.google.com/open?id=$id'), id);
    expect(ExpenseBackend.parseSheetId('hello'), isNull);
  });

  test('category catalog resolves custom and unknown names', () {
    final c = CategoryCatalog([
      const CategoryDef(name: 'Pets', iconKey: 'pets', color: Color(0xFF000000), isCustom: true),
    ]);
    expect(c.all.last.name, 'Other');
    expect(c.resolve('pets').iconKey, 'pets');
    expect(c.resolve('Something new').isCustom, isTrue);
  });

  test('demo backend add / edit / delete', () async {
    final b = DemoBackend(userEmail: 'me@x.com', userName: 'Me');
    final sheets = await b.listSheets();
    expect(sheets, isNotEmpty);
    final s = await b.createSheet('Trip', currency: 'USD');
    final x = e('n1', DateTime(2025, 3, 1), 42);
    await b.addExpense(s.id, x);
    await b.updateExpense(s.id, x, x.copyWith(amount: 50, date: DateTime(2025, 4, 1)));
    var data = await b.loadSheet(s.id);
    expect(data.expenses.single.amount, 50);
    expect(data.expenses.single.monthKey, 'April 2025');
    await b.deleteExpense(s.id, data.expenses.single);
    data = await b.loadSheet(s.id);
    expect(data.expenses, isEmpty);

    await b.removeFromApp(s.id);
    expect((await b.listSheets()).any((x) => x.id == s.id), isFalse);
    expect((await b.listHiddenSheets()).single.id, s.id);
    await b.restoreToApp(s.id);
    expect((await b.listSheets()).any((x) => x.id == s.id), isTrue);
  });
}
