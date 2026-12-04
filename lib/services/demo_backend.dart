import 'package:flutter/material.dart' show Color;
import 'dart:math';

import 'package:uuid/uuid.dart';

import '../models/category.dart';
import '../models/expense.dart';
import '../models/money_in.dart';
import '../models/sheet_models.dart';
import 'backend.dart';

/// In-memory backend with realistic sample data. Lets people explore the app
/// without a Google account; nothing is persisted.
class DemoBackend implements ExpenseBackend {
  DemoBackend({required this.userEmail, required this.userName}) {
    _seed();
  }

  final String userEmail;
  final String userName;
  final _sheets = <String, _DemoSheet>{};
  final _hidden = <String>{};
  static const _uuid = Uuid();

  Future<void> _delay() => Future.delayed(const Duration(milliseconds: 250));

  void _seed() {
    final rnd = Random(7);
    final now = DateTime.now();
    final family = _DemoSheet(
      SheetSummary(
        id: 'demo-family-0000000000000',
        name: 'Family Expenses',
        role: SheetRole.owner,
        ownerName: userName,
        ownerEmail: userEmail,
        isShared: true,
        modifiedTime: now,
      ),
      SheetMeta(
        currency: 'INR',
        ownerEmail: userEmail,
        members: [
          Member(email: userEmail, role: SheetRole.owner, name: userName, permissionId: 'p0'),
          const Member(email: 'priya@example.com', role: SheetRole.editor, name: 'Priya', permissionId: 'p1'),
          const Member(email: 'arjun@example.com', role: SheetRole.viewer, name: 'Arjun', permissionId: 'p2'),
        ],
        customCategories: const [
          CategoryDef(name: 'Pets', iconKey: 'pets', color: Color(0xFF8D6E63), isCustom: true),
        ],
      ),
    );
    final payers = [userName, 'Priya'];
    final templates = <(String, String, double, double)>[
      ('Groceries', 'Weekly groceries', 800, 3200),
      ('Food and Dining', 'Dinner out', 400, 2500),
      ('Transportation', 'Cab ride', 120, 600),
      ('Fuel', 'Petrol refill', 1500, 3500),
      ('Bills and Utilities', 'Electricity bill', 1200, 2800),
      ('Shopping', 'Clothes', 900, 5000),
      ('Healthcare', 'Pharmacy', 200, 1800),
      ('Entertainment', 'Movie tickets', 300, 1200),
      ('Household', 'Cleaning supplies', 250, 900),
      ('Personal Care', 'Salon', 300, 1500),
      ('Pets', 'Pet food', 600, 1400),
      ('Education', 'Books', 400, 2000),
    ];
    for (var m = 13; m >= 0; m--) {
      final month = DateTime(now.year, now.month - m, 1);
      final days = m == 0 ? now.day : DateTime(month.year, month.month + 1, 0).day;
      family.expenses.add(_e(DateTime(month.year, month.month, 1), 'Rent', 'Monthly rent', 22000,
          userName, 'Bank Transfer'));
      family.moneyIn.add(MoneyIn(
        id: _uuid.v4(),
        date: DateTime(month.year, month.month, 1),
        amount: 85000,
        type: MoneyIn.income,
        description: 'Salary',
        account: 'HDFC',
        createdBy: userEmail,
      ));
      final n = 10 + rnd.nextInt(12);
      for (var i = 0; i < n; i++) {
        final t = templates[rnd.nextInt(templates.length)];
        family.expenses.add(_e(
          DateTime(month.year, month.month, 1 + rnd.nextInt(days)),
          t.$1,
          t.$2,
          (t.$3 + rnd.nextDouble() * (t.$4 - t.$3)).roundToDouble(),
          payers[rnd.nextInt(payers.length)],
          PaymentMethods.all[rnd.nextInt(PaymentMethods.all.length - 1)],
        ));
      }
    }
    _sheets[family.summary.id] = family;

    final trip = _DemoSheet(
      SheetSummary(
        id: 'demo-goa-trip-00000000000',
        name: 'Goa Trip',
        role: SheetRole.editor,
        ownerName: 'Rahul',
        ownerEmail: 'rahul@example.com',
        isShared: true,
        modifiedTime: now.subtract(const Duration(days: 20)),
      ),
      SheetMeta(
        currency: 'INR',
        ownerEmail: 'rahul@example.com',
        members: [
          const Member(email: 'rahul@example.com', role: SheetRole.owner, name: 'Rahul'),
          Member(email: userEmail, role: SheetRole.editor, name: userName),
        ],
      ),
    );
    final tripStart = now.subtract(const Duration(days: 40));
    trip.expenses.addAll([
      _e(tripStart, 'Travel', 'Flight tickets', 18400, 'Rahul', 'Credit Card'),
      _e(tripStart.add(const Duration(days: 1)), 'Travel', 'Beach resort (3 nights)', 21000,
          userName, 'UPI'),
      _e(tripStart.add(const Duration(days: 1)), 'Food and Dining', 'Seafood dinner', 3200,
          'Rahul', 'UPI'),
      _e(tripStart.add(const Duration(days: 2)), 'Transportation', 'Scooter rental', 1500,
          userName, 'Cash'),
      _e(tripStart.add(const Duration(days: 2)), 'Entertainment', 'Water sports', 4500, 'Rahul',
          'Debit Card'),
      _e(tripStart.add(const Duration(days: 3)), 'Shopping', 'Souvenirs', 2300, userName, 'Cash'),
    ]);
    _sheets[trip.summary.id] = trip;

    _sheets['demo-personal-00000000000'] = _DemoSheet(
      SheetSummary(
        id: 'demo-personal-00000000000',
        name: 'Personal Expenses',
        role: SheetRole.owner,
        ownerName: userName,
        ownerEmail: userEmail,
        modifiedTime: now.subtract(const Duration(days: 2)),
      ),
      SheetMeta(
        currency: 'INR',
        ownerEmail: userEmail,
        members: [Member(email: userEmail, role: SheetRole.owner, name: userName)],
      ),
    );
  }

  Expense _e(DateTime d, String cat, String desc, double amt, String paidBy, String method) {
    final (category, subcategory) = normalizeCategory(cat, '', desc, infer: true);
    return Expense(
        id: _uuid.v4(),
        date: DateTime(d.year, d.month, d.day),
        amount: amt,
        category: category,
        subcategory: subcategory,
        description: desc,
        paidBy: paidBy,
        paymentMethod: method,
        createdBy: userEmail,
        createdAt: d,
        updatedAt: d,
      );
  }

  _DemoSheet _get(String id) {
    final s = _sheets[id];
    if (s == null) throw BackendException('Spreadsheet not found.');
    return s;
  }

  void _requireEdit(String id) {
    if (!_get(id).summary.role.canEdit) {
      throw BackendException("You don't have permission to do that.", isPermission: true);
    }
  }

  @override
  Future<List<SheetSummary>> listSheets() async {
    await _delay();
    return _sheets.values.where((s) => !_hidden.contains(s.summary.id)).map((s) => s.summary).toList()
      ..sort((a, b) => b.modifiedTime!.compareTo(a.modifiedTime!));
  }

  @override
  Future<List<SheetSummary>> listHiddenSheets() async =>
      _sheets.values.where((s) => _hidden.contains(s.summary.id)).map((s) => s.summary).toList();

  @override
  Future<SheetSummary> createSheet(String name, {required String currency}) async {
    await _delay();
    final id = 'demo-${_uuid.v4()}';
    final s = _DemoSheet(
      SheetSummary(
        id: id,
        name: name,
        role: SheetRole.owner,
        ownerName: userName,
        ownerEmail: userEmail,
        modifiedTime: DateTime.now(),
      ),
      SheetMeta(
        currency: currency,
        ownerEmail: userEmail,
        members: [Member(email: userEmail, role: SheetRole.owner, name: userName)],
      ),
    );
    _sheets[id] = s;
    return s.summary;
  }

  @override
  Future<SheetSummary> joinSheet(String linkOrId) async {
    await _delay();
    throw BackendException('Joining shared spreadsheets is not available in demo mode.');
  }

  @override
  Future<void> renameSheet(String sheetId, String name) async {
    await _delay();
    _requireEdit(sheetId);
    final s = _get(sheetId);
    s.summary = s.summary.copyWith(name: name);
  }

  @override
  Future<void> removeFromApp(String sheetId) async => _hidden.add(sheetId);

  @override
  Future<void> restoreToApp(String sheetId) async => _hidden.remove(sheetId);

  @override
  Future<void> deleteSheet(String sheetId) async {
    await _delay();
    if (!_get(sheetId).summary.isOwner) {
      throw BackendException('Only the owner can delete this spreadsheet.', isPermission: true);
    }
    _sheets.remove(sheetId);
  }

  @override
  Future<SheetData> loadSheet(String sheetId) async {
    await _delay();
    final s = _get(sheetId);
    final list = [...s.expenses]..sort((a, b) => b.date.compareTo(a.date));
    return SheetData(
      summary: s.summary,
      meta: s.meta,
      expenses: list,
      moneyIn: [...s.moneyIn]..sort((a, b) => b.date.compareTo(a.date)),
    );
  }

  @override
  Future<List<String>> refreshLayout(String sheetId) async => const [];

  @override
  Future<void> saveMeta(String sheetId, SheetMeta meta) async {
    _requireEdit(sheetId);
    _get(sheetId).meta = meta;
  }

  @override
  Future<Expense> addExpense(String sheetId, Expense expense) async {
    await _delay();
    _requireEdit(sheetId);
    _get(sheetId).expenses.add(expense);
    return expense;
  }

  @override
  Future<Expense> updateExpense(String sheetId, Expense original, Expense updated) async {
    await _delay();
    _requireEdit(sheetId);
    final list = _get(sheetId).expenses;
    final i = list.indexWhere((e) => e.id == original.id);
    if (i < 0) throw BackendException('Expense not found.');
    list[i] = updated;
    return updated;
  }

  @override
  Future<void> deleteExpense(String sheetId, Expense expense) async {
    await _delay();
    _requireEdit(sheetId);
    _get(sheetId).expenses.removeWhere((e) => e.id == expense.id);
  }

  @override
  Future<MoneyIn> addMoneyIn(String sheetId, MoneyIn entry) async {
    await _delay();
    _requireEdit(sheetId);
    _get(sheetId).moneyIn.add(entry);
    return entry;
  }

  @override
  Future<MoneyIn> updateMoneyIn(String sheetId, MoneyIn entry) async {
    await _delay();
    _requireEdit(sheetId);
    final list = _get(sheetId).moneyIn;
    final i = list.indexWhere((e) => e.id == entry.id);
    if (i < 0) throw BackendException('Entry not found.');
    list[i] = entry;
    return entry;
  }

  @override
  Future<void> deleteMoneyIn(String sheetId, MoneyIn entry) async {
    await _delay();
    _requireEdit(sheetId);
    _get(sheetId).moneyIn.removeWhere((e) => e.id == entry.id);
  }

  @override
  Future<List<Member>> listMembers(String sheetId) async {
    await _delay();
    return _get(sheetId).meta.members;
  }

  @override
  Future<void> addMember(String sheetId, String email, SheetRole role, {String? message}) async {
    await _delay();
    final s = _get(sheetId);
    if (s.meta.members.any((m) => m.email.toLowerCase() == email.toLowerCase())) {
      throw BackendException('$email already has access.');
    }
    s.meta = s.meta.copyWith(members: [
      ...s.meta.members,
      Member(email: email, role: role, permissionId: _uuid.v4()),
    ]);
  }

  @override
  Future<void> updateMemberRole(String sheetId, Member member, SheetRole role) async {
    await _delay();
    final s = _get(sheetId);
    s.meta = s.meta.copyWith(members: [
      for (final m in s.meta.members)
        m.email == member.email
            ? Member(email: m.email, role: role, name: m.name, permissionId: m.permissionId)
            : m,
    ]);
  }

  @override
  Future<void> removeMember(String sheetId, Member member) async {
    await _delay();
    final s = _get(sheetId);
    s.meta = s.meta.copyWith(
        members: s.meta.members.where((m) => m.email != member.email).toList());
  }
}

class _DemoSheet {
  _DemoSheet(this.summary, this.meta);
  SheetSummary summary;
  SheetMeta meta;
  final List<Expense> expenses = [];
  final List<MoneyIn> moneyIn = [];
}
