import '../models/expense.dart';
import '../models/money_in.dart';
import '../models/sheet_models.dart';

/// Thrown for failures that should be shown to the user as-is.
class BackendException implements Exception {
  BackendException(this.message, {this.isAuth = false, this.isPermission = false});
  final String message;
  final bool isAuth;
  final bool isPermission;
  @override
  String toString() => message;
}

/// Storage abstraction. [GoogleBackend] stores everything in the user's
/// Google Drive; [DemoBackend] keeps sample data in memory.
abstract class ExpenseBackend {
  /// Owned + shared spreadsheets, excluding ones the user removed from the app.
  Future<List<SheetSummary>> listSheets();

  /// Spreadsheets the user removed from the app (still exist in Drive).
  Future<List<SheetSummary>> listHiddenSheets();

  Future<SheetSummary> createSheet(String name, {required String currency});

  /// Adds a sheet shared with the user, from a link or ID.
  Future<SheetSummary> joinSheet(String linkOrId);

  Future<void> renameSheet(String sheetId, String name);

  /// Hides the sheet for this user only. Never touches the file.
  Future<void> removeFromApp(String sheetId);

  Future<void> restoreToApp(String sheetId);

  /// Moves the spreadsheet to the owner's Google Drive trash.
  Future<void> deleteSheet(String sheetId);

  Future<SheetData> loadSheet(String sheetId);

  Future<void> saveMeta(String sheetId, SheetMeta meta);

  /// Re-applies the spreadsheet design (formatting, filters, dashboard).
  /// Returns non-fatal problems, empty when everything was applied.
  Future<List<String>> refreshLayout(String sheetId);

  Future<Expense> addExpense(String sheetId, Expense expense);

  Future<Expense> updateExpense(String sheetId, Expense original, Expense updated);

  Future<void> deleteExpense(String sheetId, Expense expense);

  Future<MoneyIn> addMoneyIn(String sheetId, MoneyIn entry);

  Future<MoneyIn> updateMoneyIn(String sheetId, MoneyIn entry);

  Future<void> deleteMoneyIn(String sheetId, MoneyIn entry);

  Future<List<Member>> listMembers(String sheetId);

  Future<void> addMember(String sheetId, String email, SheetRole role, {String? message});

  Future<void> updateMemberRole(String sheetId, Member member, SheetRole role);

  Future<void> removeMember(String sheetId, Member member);

  /// Extracts a spreadsheet ID from a URL or returns the input if it is an ID.
  static String? parseSheetId(String input) {
    final trimmed = input.trim();
    final m = RegExp(r'/spreadsheets/d/([a-zA-Z0-9_-]{20,})').firstMatch(trimmed);
    if (m != null) return m.group(1);
    final m2 = RegExp(r'[?&]id=([a-zA-Z0-9_-]{20,})').firstMatch(trimmed);
    if (m2 != null) return m2.group(1);
    if (RegExp(r'^[a-zA-Z0-9_-]{20,}$').hasMatch(trimmed)) return trimmed;
    return null;
  }
}
