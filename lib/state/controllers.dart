import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../analytics/analytics.dart';
import '../analytics/balance.dart';
import '../models/category.dart';
import '../models/expense.dart';
import '../models/money_in.dart';
import '../models/sheet_models.dart';
import '../services/auth_service.dart';
import '../services/backend.dart';
import '../services/demo_backend.dart';
import '../services/google_backend.dart';

String errorText(Object e) => e is BackendException ? e.message : 'Something went wrong: $e';

/// App-wide preferences (device-local; never contain expense data).
class SettingsController extends ChangeNotifier {
  ThemeMode themeMode = ThemeMode.system;
  String defaultCurrency = 'INR';
  String? lastSheetId;
  SharedPreferences? _prefs;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    themeMode = ThemeMode.values.firstWhere(
      (m) => m.name == _prefs!.getString('themeMode'),
      orElse: () => ThemeMode.system,
    );
    defaultCurrency = _prefs!.getString('defaultCurrency') ?? 'INR';
    notifyListeners();
  }

  void setThemeMode(ThemeMode m) {
    themeMode = m;
    _prefs?.setString('themeMode', m.name);
    notifyListeners();
  }

  void setDefaultCurrency(String c) {
    defaultCurrency = c;
    _prefs?.setString('defaultCurrency', c);
    notifyListeners();
  }
}

/// Creates the right backend for the signed-in user.
class Session extends ChangeNotifier {
  Session(this.auth) {
    auth.addListener(_sync);
    _sync();
  }

  final AuthService auth;
  ExpenseBackend? backend;
  String? _key;

  void _sync() {
    final user = auth.user;
    String? key;
    if (auth.status == AuthStatus.signedIn && user != null) key = 'g:${user.email}';
    if (auth.status == AuthStatus.demo && user != null) key = 'demo';
    if (key == _key) return;
    _key = key;
    if (key == null) {
      backend = null;
    } else if (key == 'demo') {
      backend = DemoBackend(userEmail: user!.email, userName: user.name);
    } else {
      backend = GoogleBackend(auth.createHttpClient(), user!);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    auth.removeListener(_sync);
    super.dispose();
  }
}

/// Home screen: the user's spreadsheets.
class HomeController extends ChangeNotifier {
  HomeController(this.backend) {
    refresh();
  }

  final ExpenseBackend backend;
  List<SheetSummary> sheets = [];
  bool loading = true;
  String? error;

  List<SheetSummary> get mine => sheets.where((s) => s.isOwner).toList();
  List<SheetSummary> get shared => sheets.where((s) => !s.isOwner).toList();

  Future<void> refresh() async {
    loading = sheets.isEmpty;
    error = null;
    notifyListeners();
    try {
      sheets = await backend.listSheets();
    } catch (e) {
      error = errorText(e);
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<SheetSummary> create(String name, String currency) async {
    final s = await backend.createSheet(name, currency: currency);
    sheets = [s, ...sheets];
    notifyListeners();
    return s;
  }

  Future<SheetSummary> join(String link) async {
    final s = await backend.joinSheet(link);
    sheets = [s, ...sheets.where((x) => x.id != s.id)];
    notifyListeners();
    return s;
  }

  Future<void> rename(SheetSummary s, String name) async {
    await backend.renameSheet(s.id, name);
    _replace(s.copyWith(name: name));
  }

  void updateLocal(SheetSummary s) => _replace(s);

  void _replace(SheetSummary s) {
    sheets = [for (final x in sheets) x.id == s.id ? s : x];
    notifyListeners();
  }

  Future<void> removeFromApp(SheetSummary s) async {
    await backend.removeFromApp(s.id);
    sheets = sheets.where((x) => x.id != s.id).toList();
    notifyListeners();
  }

  Future<void> delete(SheetSummary s) async {
    await backend.deleteSheet(s.id);
    sheets = sheets.where((x) => x.id != s.id).toList();
    notifyListeners();
  }

  Future<void> restore(String id) async {
    await backend.restoreToApp(id);
    await refresh();
  }
}

/// One open spreadsheet: expenses, dashboard filter, collaborators.
class SheetController extends ChangeNotifier {
  SheetController({required this.backend, required this.initial, required this.user}) {
    summary = initial;
    load();
  }

  final ExpenseBackend backend;
  final SheetSummary initial;
  final AppUser user;
  static const _uuid = Uuid();

  late SheetSummary summary;
  SheetMeta meta = const SheetMeta();
  List<Expense> expenses = [];
  List<MoneyIn> moneyIn = [];
  bool loading = true;
  bool loaded = false;
  String? error;

  DashboardFilter _filter = DashboardFilter.initial();
  DashboardFilter get filter => _filter;
  set filter(DashboardFilter f) {
    _filter = f;
    _analytics = null;
    notifyListeners();
  }

  Analytics? _analytics;
  Analytics get analytics => _analytics ??= Analytics.compute(expenses, _filter);

  CategoryCatalog? _catalog;
  CategoryCatalog get categories =>
      _catalog ??= CategoryCatalog(meta.customCategories, meta.customSubcategories);

  bool get canEdit => summary.role.canEdit;

  /// Names offered in the "Paid by" picker.
  List<String> get payers {
    final names = <String>{user.name};
    for (final m in meta.members) {
      names.add(m.displayName);
    }
    for (final e in expenses) {
      if (e.paidBy.isNotEmpty) names.add(e.paidBy);
    }
    return names.toList();
  }

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      final data = await backend.loadSheet(summary.id);
      summary = data.summary;
      meta = data.meta;
      expenses = data.expenses;
      moneyIn = data.moneyIn;
      loaded = true;
      _invalidate();
      _adoptNewCategories();
    } catch (e) {
      error = errorText(e);
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Categories or subcategories that were typed directly into the Google
  /// Sheet become real choices: listed in the app, and (for editors) saved
  /// so the sheet's dropdowns and Dashboard include them too.
  void _adoptNewCategories() {
    final missing =
        categories.missingFrom(expenses.map((e) => (e.category, e.subcategory)));
    if (missing.categories.isEmpty && missing.subcategories.isEmpty) return;
    final updated = meta.copyWith(
      customCategories: [
        ...meta.customCategories,
        for (final name in missing.categories)
          CategoryDef(
            name: name,
            iconKey: 'tag',
            color: customCategoryColors[name.hashCode.abs() % customCategoryColors.length],
            isCustom: true,
          ),
      ],
      customSubcategories: {
        ...meta.customSubcategories,
        for (final e in missing.subcategories.entries)
          e.key: [...(meta.customSubcategories[e.key] ?? const <String>[]), ...e.value],
      },
    );
    if (canEdit) {
      saveMeta(updated).then((_) {}, onError: (_) {});
    } else {
      meta = updated;
      _invalidate();
    }
  }

  void _invalidate() {
    _analytics = null;
    _catalog = null;
  }

  void _sort() => expenses.sort((a, b) {
        final c = b.date.compareTo(a.date);
        return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
      });

  Expense newExpense({
    required DateTime date,
    required double amount,
    required String category,
    String subcategory = '',
    String description = '',
    String paidBy = '',
    String paymentMethod = 'Cash',
    String notes = '',
  }) =>
      Expense(
        id: _uuid.v4(),
        date: date,
        amount: amount,
        category: category,
        subcategory: subcategory,
        description: description,
        paidBy: paidBy,
        paymentMethod: paymentMethod,
        notes: notes,
        createdBy: user.email,
      );

  /// Optimistic: the UI updates immediately and rolls back on failure.
  Future<void> addExpense(Expense e) async {
    expenses = [e, ...expenses];
    _sort();
    _invalidate();
    notifyListeners();
    try {
      await backend.addExpense(summary.id, e);
    } catch (_) {
      expenses = expenses.where((x) => x.id != e.id).toList();
      _invalidate();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> updateExpense(Expense original, Expense updated) async {
    updated = updated.copyWith(updatedAt: DateTime.now());
    final before = expenses;
    expenses = [for (final x in expenses) x.id == original.id ? updated : x];
    _sort();
    _invalidate();
    notifyListeners();
    try {
      await backend.updateExpense(summary.id, original, updated);
    } catch (_) {
      expenses = before;
      _invalidate();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deleteExpense(Expense e) async {
    final before = expenses;
    expenses = expenses.where((x) => x.id != e.id).toList();
    _invalidate();
    notifyListeners();
    try {
      await backend.deleteExpense(summary.id, e);
    } catch (_) {
      expenses = before;
      _invalidate();
      notifyListeners();
      rethrow;
    }
  }

  // ------------------------------------------------------------ money in

  /// Money in for the dashboard's current period.
  double get periodMoneyIn => Balances.moneyInFor(moneyIn, _filter);

  /// The borrowed part of [periodMoneyIn].
  double get periodBorrowed => Balances.borrowedFor(moneyIn, _filter);

  MonthBalance balanceFor(DateTime month) => Balances.month(expenses, moneyIn, month);

  /// Account names used so far, for suggestions.
  List<String> get accounts =>
      ({for (final e in moneyIn) if (e.account.isNotEmpty) e.account}.toList()..sort());

  MoneyIn newMoneyIn({
    required DateTime date,
    required double amount,
    required String type,
    String description = '',
    String account = '',
    String notes = '',
  }) =>
      MoneyIn(
        id: _uuid.v4(),
        date: date,
        amount: amount,
        type: type,
        description: description,
        account: account,
        notes: notes,
        createdBy: user.email,
      );

  void _sortMoneyIn() => moneyIn.sort((a, b) {
        final c = b.date.compareTo(a.date);
        return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
      });

  Future<void> addMoneyIn(MoneyIn e) async {
    moneyIn = [e, ...moneyIn];
    _sortMoneyIn();
    notifyListeners();
    try {
      await backend.addMoneyIn(summary.id, e);
    } catch (_) {
      moneyIn = moneyIn.where((x) => x.id != e.id).toList();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> updateMoneyIn(MoneyIn updated) async {
    updated = updated.copyWith(updatedAt: DateTime.now());
    final before = moneyIn;
    moneyIn = [for (final x in moneyIn) x.id == updated.id ? updated : x];
    _sortMoneyIn();
    notifyListeners();
    try {
      await backend.updateMoneyIn(summary.id, updated);
    } catch (_) {
      moneyIn = before;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deleteMoneyIn(MoneyIn e) async {
    final before = moneyIn;
    moneyIn = moneyIn.where((x) => x.id != e.id).toList();
    notifyListeners();
    try {
      await backend.deleteMoneyIn(summary.id, e);
    } catch (_) {
      moneyIn = before;
      notifyListeners();
      rethrow;
    }
  }

  /// Call before adding an entry dated [date]; see [Balances.pending].
  CarryOver? pendingCarryOver(DateTime date) => Balances.pending(expenses, moneyIn, date);

  /// Records the confirmed carry-over: an opening balance in the new month
  /// and, if the amount was changed, the untallied difference in the old one.
  Future<void> applyCarryOver(CarryOver offer, double accepted) async {
    final plan = Balances.plan(offer, accepted);
    final lastDay = DateTime(offer.to.year, offer.to.month, 0);
    final fromName = Expense.monthTitle(offer.from);
    final toName = Expense.monthTitle(offer.to);
    if (plan.untalliedSpending > 0) {
      await addExpense(newExpense(
        date: lastDay,
        amount: plan.untalliedSpending,
        category: untalliedCategory,
        description: 'Untallied amount',
        paymentMethod: 'Other',
        notes: 'Difference found when carrying the balance over to $toName',
      ));
    }
    if (plan.untalliedMoneyIn > 0) {
      await addMoneyIn(newMoneyIn(
        date: lastDay,
        amount: plan.untalliedMoneyIn,
        type: MoneyIn.other,
        description: 'Untallied amount',
        notes: 'Difference found when carrying the balance over to $toName',
      ));
    }
    if (plan.opening > 0) {
      await addMoneyIn(newMoneyIn(
        date: offer.to,
        amount: plan.opening,
        type: MoneyIn.openingBalance,
        description: 'Carried over from $fromName',
      ));
    }
  }

  Expense? byId(String id) {
    for (final e in expenses) {
      if (e.id == id) return e;
    }
    return null;
  }

  Future<void> saveMeta(SheetMeta m) async {
    final before = meta;
    meta = m;
    _invalidate();
    notifyListeners();
    try {
      await backend.saveMeta(summary.id, m);
    } catch (_) {
      meta = before;
      _invalidate();
      notifyListeners();
      rethrow;
    }
  }

  /// Re-applies the Google Sheet design; returns problems (empty = all good).
  Future<List<String>> refreshLayout() => backend.refreshLayout(summary.id);

  /// Adds a subcategory to [category] for everyone using this spreadsheet.
  Future<void> addSubcategory(String category, String name) async {
    final current = meta.customSubcategories[category] ?? const <String>[];
    await saveMeta(meta.copyWith(customSubcategories: {
      ...meta.customSubcategories,
      category: [...current, name],
    }));
  }

  Future<void> removeSubcategory(String category, String name) async {
    final left = (meta.customSubcategories[category] ?? const <String>[])
        .where((s) => s != name)
        .toList();
    await saveMeta(meta.copyWith(customSubcategories: {
      for (final e in meta.customSubcategories.entries)
        if (e.key != category) e.key: e.value,
      if (left.isNotEmpty) category: left,
    }));
  }

  Future<void> rename(String name) async {
    await backend.renameSheet(summary.id, name);
    summary = summary.copyWith(name: name);
    notifyListeners();
  }
}

/// Collaborators of one spreadsheet.
class MembersController extends ChangeNotifier {
  MembersController(this.backend, this.sheetId) {
    refresh();
  }

  final ExpenseBackend backend;
  final String sheetId;
  List<Member> members = [];
  bool loading = true;
  String? error;

  Future<void> refresh() async {
    error = null;
    loading = members.isEmpty;
    notifyListeners();
    try {
      members = await backend.listMembers(sheetId);
    } catch (e) {
      error = errorText(e);
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> invite(String email, SheetRole role, {String? message}) async {
    await backend.addMember(sheetId, email, role, message: message);
    await refresh();
  }

  Future<void> changeRole(Member m, SheetRole role) async {
    await backend.updateMemberRole(sheetId, m, role);
    await refresh();
  }

  Future<void> remove(Member m) async {
    await backend.removeMember(sheetId, m);
    await refresh();
  }
}
