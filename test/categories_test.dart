import 'package:expense_tracker/models/category.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/auth_service.dart';
import 'package:expense_tracker/services/demo_backend.dart';
import 'package:expense_tracker/state/controllers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('finds categories and subcategories that are not listed yet', () {
    final catalog = CategoryCatalog(const [], const {
      'Groceries': ['Sweets'],
    });
    final missing = catalog.missingFrom([
      ('Groceries', 'Vegetables'), // built in
      ('Groceries', 'sweets'), // already added (case differs)
      ('Groceries', 'Dry fruits'), // new subcategory of a built-in category
      ('groceries', 'Dry Fruits'), // same again, different case
      ('Pets', 'Food'), // new category with a subcategory
      ('Pets', ''),
      ('pets', 'Vet'),
      ('Meat', ''), // an old name that is now a subcategory: not re-created
      ('', 'x'),
    ]);
    expect(missing.categories, ['Pets']);
    expect(missing.subcategories, {
      'Groceries': ['Dry fruits'],
      'Pets': ['Food', 'Vet'],
    });
    expect(catalog.missingFrom([('Groceries', 'Eggs'), ('Other', '')]).categories, isEmpty);
  });

  test('names typed into the sheet become choices, and are saved for everyone', () async {
    final backend = DemoBackend(userEmail: 'me@x.com', userName: 'Me');
    final sheet = await backend.createSheet('Test', currency: 'INR');
    // As if someone typed these rows directly in Google Sheets.
    await backend.addExpense(sheet.id,
        Expense(id: '1', date: DateTime(2026, 12, 1), amount: 500, category: 'Pets', subcategory: 'Vet'));
    await backend.addExpense(sheet.id,
        Expense(id: '2', date: DateTime(2026, 12, 2), amount: 90, category: 'Groceries', subcategory: 'Dry fruits'));

    final c = SheetController(
      backend: backend,
      initial: sheet,
      user: const AppUser(email: 'me@x.com', name: 'Me'),
    );
    await c.load();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(c.categories.contains('Pets'), isTrue);
    expect(c.categories.subcategoriesOf('Pets'), ['Vet']);
    expect(c.categories.subcategoriesOf('Groceries'), contains('Dry fruits'));

    final saved = (await backend.loadSheet(sheet.id)).meta;
    expect(saved.customCategories.map((x) => x.name), ['Pets']);
    expect(saved.customSubcategories['Groceries'], ['Dry fruits']);

    // Loading again does not add them twice.
    await c.load();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.meta.customCategories.length, 1);
    expect(c.meta.customSubcategories['Pets'], ['Vet']);
  });

  test('adding and removing a subcategory', () async {
    final backend = DemoBackend(userEmail: 'me@x.com', userName: 'Me');
    final sheet = await backend.createSheet('Test', currency: 'INR');
    final c = SheetController(
      backend: backend,
      initial: sheet,
      user: const AppUser(email: 'me@x.com', name: 'Me'),
    );
    await c.load();
    await c.addSubcategory('Food and Dining', 'Sweets');
    expect(c.categories.subcategoriesOf('Food and Dining'), contains('Sweets'));
    await c.removeSubcategory('Food and Dining', 'Sweets');
    expect(c.categories.subcategoriesOf('Food and Dining'), isNot(contains('Sweets')));
    expect(c.meta.customSubcategories, isEmpty);
  });
}
