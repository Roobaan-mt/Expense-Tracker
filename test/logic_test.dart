import 'package:flutter/painting.dart' show Color;
import 'package:expense_tracker/analytics/analytics.dart';
import 'package:expense_tracker/models/category.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/screens/expense_list_view.dart';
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

    test('round-trips through a sheet row', () {
      final x = Expense(
        id: 'abc',
        date: DateTime(2026, 2, 28),
        amount: 1234.5,
        category: 'Food and Dining',
        subcategory: 'Snacks',
        description: '=HYPERLINK("x")',
        paidBy: 'Priya',
        paymentMethod: 'Credit Card',
        notes: 'n',
      );
      final row = x.toRow();
      expect(row.length, Expense.headers.length);
      expect(row.length, Expense.columnCount);
      expect(row[Expense.colDate], '2026-02-28');
      expect(row[Expense.colSubcategory], 'Snacks');
      expect(row[Expense.colAmount], 1234.5);
      expect(row[Expense.colId], 'abc');
      expect(row[Expense.colDescription], "'=HYPERLINK(\"x\")",
          reason: 'formula injection is neutralised');

      // Sheets returns dates as serial numbers with SERIAL_NUMBER rendering.
      final serial = DateTime.utc(2026, 2, 28).difference(DateTime.utc(1899, 12, 30)).inDays;
      final parsed = Expense.fromRow([...row]..[Expense.colDate] = serial)!;
      expect(parsed.id, 'abc');
      expect(parsed.date, DateTime(2026, 2, 28));
      expect(parsed.amount, 1234.5);
      expect(parsed.category, 'Food and Dining');
      expect(parsed.subcategory, 'Snacks');
      expect(parsed.categoryPath, 'Food and Dining › Snacks');
      expect(parsed.paymentMethod, 'Credit Card');
      expect(parsed.paidBy, 'Priya');
    });

    test('title falls back from description to subcategory to category', () {
      Expense e(String sub, String desc) => Expense(
          id: '1', date: DateTime(2026), amount: 1, category: 'Groceries', subcategory: sub, description: desc);
      expect(e('Meat', 'Chicken').title, 'Chicken');
      expect(e('Meat', '').title, 'Meat');
      expect(e('', '').title, 'Groceries');
    });

    test('ignores blank or broken rows', () {
      expect(Expense.fromRow([]), isNull);
      expect(Expense.fromRow(['2025-01-02', 'Food', '', 'x', 10]), isNull, reason: 'no ID');
      expect(Expense.fromRow(['not a date', '', '', '', 10, '', '', '', 'id']), isNull);
      expect(Expense.fromRow(['2025-01-02', '', '', '', 'abc', '', '', '', 'id']), isNull);
      expect(Expense.fromRow(['2025-01-02', '', '', '', '₹1,200', '', '', '', 'id'])!.amount, 1200);
      expect(Expense.fromRow(['2025-01-02', '', '', '', 5], fallbackId: 'new')!.id, 'new');
    });
  });

  group('older sheet layouts', () {
    String id(int r) => 'gen-$r';

    test('v1 (ID first, header on row 1) is read and brought up to date', () {
      final rows = <List<Object?>>[
        ['ID', 'Date', 'Amount', 'Category', 'Description', 'Paid By', 'Payment Method', 'Notes'],
        ['id1', '2026-11-30', 2000, 'Investments', 'Mutual fund', 'Sam', 'UPI', 'note'],
        ['', '2026-11-30', 300, 'Fuel', 'Petrol', 'Sam', 'Cash', ''],
      ];
      expect(Expense.detectLayout(rows), SheetLayout.v1);
      final list = Expense.parseTab(rows, newId: id);
      expect(list.length, 2);
      expect(list[0].id, 'id1');
      expect(list[0].categoryPath, 'Investments › Mutual fund');
      expect(list[0].description, 'Mutual fund', reason: 'descriptions are kept');
      expect(list[1].id, 'gen-2');
      expect(list[1].categoryPath, 'Transportation › Fuel');
    });

    test('v2 (no Subcategory column) is read and brought up to date', () {
      const header = ['Date', 'Description', 'Category', 'Amount', 'Payment Method', 'Paid By', 'Notes', 'ID'];
      final rows = <List<Object?>>[
        ['November 2026 – Expenses'], [''], [], header,
        ['2026-11-30', 'Chicken', 'Meat', 200, 'UPI', 'Sam', '', 'a'],
        ['2026-11-30', 'Vegetables', 'Groceries', 40, 'UPI', 'Sam', '', 'b'],
        ['2026-11-30', 'Pampers', 'Household', 600, 'UPI', 'Sam', '', 'c'],
        ['2026-11-30', 'Weekend trip', 'Trips', 3000, 'UPI', 'Sam', '', 'd'],
        ['2026-11-30', 'Rent', 'Rent', 9000, 'UPI', 'Sam', '', 'e'],
        ['2026-11-30', 'To a friend', 'Family & Transfers', 500, 'UPI', 'Sam', '', 'f'],
        ['2026-11-30', 'Something unusual', 'Shopping', 10, 'UPI', 'Sam', '', 'g'],
      ];
      expect(Expense.detectLayout(rows), SheetLayout.v2);
      final by = {for (final e in Expense.parseTab(rows, newId: id)) e.id: e};
      expect(by.length, 7);
      expect(by['a']!.categoryPath, 'Groceries › Meat');
      expect(by['a']!.description, 'Chicken');
      expect(by['a']!.amount, 200);
      expect(by['a']!.paymentMethod, 'UPI');
      expect(by['b']!.categoryPath, 'Groceries › Vegetables');
      expect(by['c']!.categoryPath, 'Shopping › Baby items');
      expect(by['d']!.categoryPath, 'Travel › Trips');
      expect(by['e']!.categoryPath, 'Housing › Rent');
      expect(by['f']!.categoryPath, 'Family & Transfers', reason: 'no guess when unsure');
      expect(by['g']!.categoryPath, 'Shopping');
    });

    test('v3 rows are taken as written and missing IDs are reported', () {
      final rows = <List<Object?>>[
        ['December 2026 – Expenses'], [''], [], Expense.headers,
        ['2026-12-01', 'Groceries', 'Eggs', '', 60, 'Cash', 'Sam', '', 'x'],
        ['2026-12-02', 'Groceries', '', 'Chicken', 200, 'Cash', 'Sam', ''],
      ];
      expect(Expense.detectLayout(rows), SheetLayout.v3);
      final missing = <int>[];
      final list = Expense.parseTab(rows, newId: id, onMissingId: (r, e) => missing.add(r));
      expect(list[0].categoryPath, 'Groceries › Eggs');
      expect(list[1].subcategory, '', reason: 'current-layout rows are never guessed');
      expect(list[1].id, 'gen-5');
      expect(missing, [5]);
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

  test('expense list filters by category and subcategory', () {
    Expense x(String id, String cat, String sub) => Expense(
        id: id, date: DateTime(2026, 12, 1), amount: 10, category: cat, subcategory: sub);
    final all = [
      x('1', 'Groceries', 'Meat'),
      x('2', 'Groceries', 'Vegetables'),
      x('3', 'Entertainment', 'Subscriptions'),
      x('4', 'Bills and Utilities', 'Subscriptions'),
      x('5', 'Groceries', ''),
    ];
    List<String> ids(ExpenseQuery q) => q.apply(all).map((e) => e.id).toList()..sort();
    expect(ids(const ExpenseQuery(subcategories: {'Groceries › Meat'})), ['1']);
    expect(ids(const ExpenseQuery(subcategories: {'Groceries › Meat', 'Groceries › Vegetables'})),
        ['1', '2']);
    // Same subcategory name under two categories stays separate.
    expect(ids(const ExpenseQuery(subcategories: {'Entertainment › Subscriptions'})), ['3']);
    expect(ids(const ExpenseQuery(categories: {'Groceries'})), ['1', '2', '5']);
    expect(ids(const ExpenseQuery(categories: {'Groceries'}, subcategories: {'Groceries › Meat'})), ['1']);
    expect(const ExpenseQuery(subcategories: {'a'}).activeFilters, 1);
    expect(ids(const ExpenseQuery(search: 'vegetables')), ['2']);
  });

  test('parses sheet links and IDs', () {
    const id = '1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789';
    expect(ExpenseBackend.parseSheetId('https://docs.google.com/spreadsheets/d/$id/edit#gid=0'), id);
    expect(ExpenseBackend.parseSheetId(id), id);
    expect(ExpenseBackend.parseSheetId('https://drive.google.com/open?id=$id'), id);
    expect(ExpenseBackend.parseSheetId('hello'), isNull);
  });

  test('category catalog: custom categories, subcategories and renamed ones', () {
    final c = CategoryCatalog([
      const CategoryDef(name: 'Pets', iconKey: 'pets', color: Color(0xFF000000), isCustom: true),
      // Was custom in older sheets; now built in or a subcategory.
      const CategoryDef(name: 'Loans & EMI', iconKey: 'loan', color: Color(0xFF000000), isCustom: true),
      const CategoryDef(name: 'Trips', iconKey: 'car', color: Color(0xFF000000), isCustom: true),
    ], {
      'Groceries': ['Sweets', 'eggs'],
      'Pets': ['Food'],
    });
    expect(c.all.last.name, 'Other');
    expect(c.all.where((x) => x.name == 'Loans & EMI').length, 1);
    expect(c.all.any((x) => x.name == 'Trips'), isFalse);
    expect(c.resolve('pets').iconKey, 'pets');
    expect(c.subcategoriesOf('Pets'), ['Food']);
    expect(c.subcategoriesOf('Groceries'),
        ['Vegetables', 'Fruits', 'Meat', 'Eggs', 'Milk', 'Dairy', 'Provisions', 'Sweets']);
    expect(c.subcategoriesOf('Food and Dining'), contains('Snacks'));
    expect(c.allSubcategories.toSet().length, c.allSubcategories.length);
    expect(c.resolve('Something new').isCustom, isTrue);
    // Every category name is unique.
    expect(c.all.map((x) => x.name).toSet().length, c.all.length);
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
