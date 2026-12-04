import 'package:intl/intl.dart';

import 'category.dart';

/// How a monthly tab is laid out. Older spreadsheets are converted to [v3].
enum SheetLayout {
  /// Original: header on row 1, ID first.
  v1,

  /// Title rows, header on row 4, no Subcategory column.
  v2,

  /// Current: Date, Category, Subcategory, Description, Amount, …
  v3,
}

/// A single expense row. Stored as one row in a monthly tab of the spreadsheet.
class Expense {
  Expense({
    required this.id,
    required this.date,
    required this.amount,
    required this.category,
    this.subcategory = '',
    this.description = '',
    this.paidBy = '',
    this.paymentMethod = 'Cash',
    this.notes = '',
    this.createdBy = '',
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;

  /// Date only (time component is ignored).
  final DateTime date;
  final double amount;
  final String category;

  /// Optional second level, e.g. Groceries › Vegetables.
  final String subcategory;

  /// Optional free text.
  final String description;
  final String paidBy;
  final String paymentMethod;
  final String notes;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// What to show as the expense's name.
  String get title => description.isNotEmpty
      ? description
      : (subcategory.isNotEmpty ? subcategory : category);

  /// "Groceries › Vegetables", or just the category.
  String get categoryPath => subcategory.isEmpty ? category : '$category › $subcategory';

  /// Monthly tab layout (v3): title on row 1, subtitle on row 2, header on
  /// [headerRow], expenses from [firstDataRow]. Columns A–H are for people;
  /// I–L are bookkeeping columns the app uses (hidden in the sheet).
  static const List<String> headers = [
    'Date',
    'Category',
    'Subcategory',
    'Description',
    'Amount',
    'Payment Method',
    'Paid By',
    'Notes',
    'ID',
    'Created By',
    'Created At',
    'Updated At',
  ];

  static const int headerRow = 4;
  static const int firstDataRow = 5;

  /// 0-based column indexes in the v3 layout.
  static const int colDate = 0, colCategory = 1, colSubcategory = 2, colDescription = 3,
      colAmount = 4, colPayment = 5, colPaidBy = 6, colNotes = 7, colId = 8;

  /// Column letters, for formulas and ranges.
  static const String letterDate = 'A', letterCategory = 'B', letterSubcategory = 'C',
      letterAmount = 'E', letterPayment = 'F', letterPaidBy = 'G', letterNotes = 'H',
      letterId = 'I', letterLast = 'L';

  static const int columnCount = 12;

  /// Works out which layout a monthly tab uses from its first rows.
  static SheetLayout detectLayout(List<List<Object?>> rows) {
    String cell(int r, int c) =>
        r < rows.length && c < rows[r].length && rows[r][c] != null ? '${rows[r][c]}'.trim() : '';
    if (cell(0, 0) == 'ID') return SheetLayout.v1;
    if (cell(headerRow - 1, 1) == 'Description') return SheetLayout.v2;
    return SheetLayout.v3;
  }

  /// Parses every expense of a monthly tab, whatever its layout. Expenses
  /// from older layouts are brought up to date (see [normalizeCategory]).
  /// [onMissingId] is called with the 0-based row index of v3 rows that
  /// were typed into the sheet without an ID.
  static List<Expense> parseTab(
    List<List<Object?>> rows, {
    required String Function(int row) newId,
    void Function(int row, Expense e)? onMissingId,
  }) {
    final layout = detectLayout(rows);
    final out = <Expense>[];
    final start = layout == SheetLayout.v1 ? 1 : firstDataRow - 1;
    for (var r = start; r < rows.length; r++) {
      final row = rows[r];
      final Expense? e = switch (layout) {
        SheetLayout.v1 => _fromV1(row, newId(r)),
        SheetLayout.v2 => _fromV2(row, newId(r)),
        SheetLayout.v3 => fromRow(row, fallbackId: newId(r)),
      };
      if (e == null) continue;
      if (layout == SheetLayout.v3) {
        final hasId = row.length > colId && '${row[colId] ?? ''}'.trim().isNotEmpty;
        if (!hasId) onMissingId?.call(r, e);
        out.add(e);
      } else {
        final (cat, sub) = normalizeCategory(e.category, e.subcategory, e.description, infer: true);
        out.add(e.copyWith(category: cat, subcategory: sub));
      }
    }
    return out;
  }

  /// "March 2025" — the monthly section this expense belongs to.
  String get monthKey => monthTitle(date);

  static String monthTitle(DateTime d) => DateFormat('MMMM yyyy', 'en_US').format(d);

  static DateTime? parseMonthTitle(String title) {
    try {
      return DateFormat('MMMM yyyy', 'en_US').parseStrict(title.trim());
    } catch (_) {
      return null;
    }
  }

  Expense copyWith({
    String? id,
    DateTime? date,
    double? amount,
    String? category,
    String? subcategory,
    String? description,
    String? paidBy,
    String? paymentMethod,
    String? notes,
    String? createdBy,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Expense(
      id: id ?? this.id,
      date: date ?? this.date,
      amount: amount ?? this.amount,
      category: category ?? this.category,
      subcategory: subcategory ?? this.subcategory,
      description: description ?? this.description,
      paidBy: paidBy ?? this.paidBy,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      notes: notes ?? this.notes,
      createdBy: createdBy ?? this.createdBy,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Values written to the sheet (v3 column order) with USER_ENTERED.
  List<Object> toRow() => [
        DateFormat('yyyy-MM-dd').format(date),
        _safeText(category),
        _safeText(subcategory),
        _safeText(description),
        amount,
        _safeText(paymentMethod),
        _safeText(paidBy),
        _safeText(notes),
        id,
        _safeText(createdBy),
        createdAt.toUtc().toIso8601String(),
        updatedAt.toUtc().toIso8601String(),
      ];

  /// Parses a v3 row read with valueRenderOption=UNFORMATTED_VALUE and
  /// dateTimeRenderOption=SERIAL_NUMBER. Returns null for blank/invalid rows.
  ///
  /// Rows typed directly into Google Sheets may lack an ID; pass [fallbackId]
  /// to accept them (the caller writes the ID back).
  static Expense? fromRow(List<Object?> row, {String? fallbackId}) {
    String s(int i) => i < row.length && row[i] != null ? row[i].toString() : '';
    return _build(
      id: s(colId).trim().isEmpty ? (fallbackId ?? '') : s(colId).trim(),
      date: row.length > colDate ? row[colDate] : null,
      amount: row.length > colAmount ? row[colAmount] : null,
      category: s(colCategory),
      subcategory: s(colSubcategory),
      description: s(colDescription),
      paidBy: s(colPaidBy),
      paymentMethod: s(colPayment),
      notes: s(colNotes),
      createdBy: s(9),
      createdAt: s(10),
      updatedAt: s(11),
    );
  }

  /// v2 row: Date, Description, Category, Amount, Payment Method, Paid By,
  /// Notes, ID, Created By, Created At, Updated At.
  static Expense? _fromV2(List<Object?> row, String fallbackId) {
    String s(int i) => i < row.length && row[i] != null ? row[i].toString() : '';
    return _build(
      id: s(7).trim().isEmpty ? fallbackId : s(7).trim(),
      date: row.isNotEmpty ? row[0] : null,
      amount: row.length > 3 ? row[3] : null,
      category: s(2),
      subcategory: '',
      description: s(1),
      paidBy: s(5),
      paymentMethod: s(4),
      notes: s(6),
      createdBy: s(8),
      createdAt: s(9),
      updatedAt: s(10),
    );
  }

  /// v1 row: ID, Date, Amount, Category, Description, Paid By, Payment
  /// Method, Notes, Created By, Created At, Updated At.
  static Expense? _fromV1(List<Object?> row, String fallbackId) {
    String s(int i) => i < row.length && row[i] != null ? row[i].toString() : '';
    return _build(
      id: s(0).trim().isEmpty ? fallbackId : s(0).trim(),
      date: row.length > 1 ? row[1] : null,
      amount: row.length > 2 ? row[2] : null,
      category: s(3),
      subcategory: '',
      description: s(4),
      paidBy: s(5),
      paymentMethod: s(6),
      notes: s(7),
      createdBy: s(8),
      createdAt: s(9),
      updatedAt: s(10),
    );
  }

  static Expense? _build({
    required String id,
    required Object? date,
    required Object? amount,
    required String category,
    required String subcategory,
    required String description,
    required String paidBy,
    required String paymentMethod,
    required String notes,
    required String createdBy,
    required String createdAt,
    required String updatedAt,
  }) {
    if (id.isEmpty) return null;
    final d = parseCellDate(date);
    if (d == null) return null;
    final a = parseCellNumber(amount);
    if (a == null) return null;
    return Expense(
      id: id,
      date: d,
      amount: a,
      category: category.isEmpty ? 'Other' : category,
      subcategory: subcategory,
      description: description,
      paidBy: paidBy,
      paymentMethod: paymentMethod.isEmpty ? 'Other' : paymentMethod,
      notes: notes,
      createdBy: createdBy,
      createdAt: DateTime.tryParse(createdAt)?.toLocal(),
      updatedAt: DateTime.tryParse(updatedAt)?.toLocal(),
    );
  }

  static DateTime? parseCellDate(Object? v) {
    if (v == null) return null;
    if (v is num) {
      // Google Sheets serial date: days since 1899-12-30.
      final d = DateTime.utc(1899, 12, 30).add(Duration(days: v.floor()));
      return DateTime(d.year, d.month, d.day);
    }
    final str = v.toString().trim();
    if (str.isEmpty) return null;
    final iso = DateTime.tryParse(str);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);
    for (final f in ['d/M/yyyy', 'M/d/yyyy', 'd-M-yyyy', 'd MMM yyyy']) {
      try {
        final d = DateFormat(f, 'en_US').parseStrict(str);
        return DateTime(d.year, d.month, d.day);
      } catch (_) {}
    }
    return null;
  }

  static double? parseCellNumber(Object? v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().replaceAll(RegExp(r'[^0-9.\-]'), ''));
  }

  /// Prevents user text from being interpreted as a formula.
  static String _safeText(String v) {
    if (v.isEmpty) return v;
    const risky = ['=', '+', '-', '@'];
    return risky.contains(v[0]) ? "'$v" : v;
  }
}
