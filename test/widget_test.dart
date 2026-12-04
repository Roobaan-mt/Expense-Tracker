import 'package:expense_tracker/main.dart';
import 'package:expense_tracker/services/auth_service.dart';
import 'package:expense_tracker/state/controllers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> settle(WidgetTester t, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('demo: open a spreadsheet, add an expense, view list', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final settings = SettingsController();
    await settings.load();
    final auth = AuthService()..startDemo();
    await tester.pumpWidget(ExpenseApp(settings: settings, auth: auth));
    await settle(tester);

    expect(find.text('Family Expenses'), findsOneWidget);
    expect(find.textContaining('Shared with me'), findsOneWidget);

    await tester.tap(find.text('Family Expenses'));
    await settle(tester, 15);
    expect(find.text('Monthly'), findsOneWidget);
    // Balance card: the demo sheet has a salary each month.
    expect(find.text('Balance'), findsOneWidget);
    expect(find.text('Remaining balance'), findsOneWidget, reason: 'on the spend card');
    expect(find.text('Own money'), findsOneWidget);
    expect(find.text('Borrowed'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Spending by category'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Spending by category'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Monthly'), -300,
        scrollable: find.byType(Scrollable).first);

    // Switch to yearly and all time.
    await tester.tap(find.text('All time'));
    await settle(tester);
    expect(find.text('Total spent, all time'), findsOneWidget);

    // Add an expense.
    await tester.tap(find.text('Add expense'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, '321');
    await tester.tap(find.text('Groceries'));
    await tester.pump();
    await tester.ensureVisible(find.text('Save expense'));
    await tester.tap(find.text('Save expense'));
    await settle(tester, 15);

    // Find it in the expense list.
    await tester.tap(find.text('Expenses'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Search expenses'), '321');
    await settle(tester, 4);
    expect(find.text('1 expense'), findsOneWidget);
  });
}
