import 'package:intl/intl.dart';

/// A single expense row. Stored as one row in a monthly tab of the spreadsheet.
class Expense {
  Expense({
    required this.id,
    required this.date,
    required this.amount,
    required this.category,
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
  final String description;
  final String paidBy;
  final String paymentMethod;
  final String notes;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Column order in every monthly tab.
  static const List<String> headers = [
    'ID',
    'Date',
    'Amount',
    'Category',
    'Description',
    'Paid By',
    'Payment Method',
    'Notes',
    'Created By',
    'Created At',
    'Updated At',
  ];

  static const int columnCount = 11;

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
      description: description ?? this.description,
      paidBy: paidBy ?? this.paidBy,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      notes: notes ?? this.notes,
      createdBy: createdBy ?? this.createdBy,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Values written to the sheet with valueInputOption=USER_ENTERED.
  List<Object> toRow() => [
        id,
        DateFormat('yyyy-MM-dd').format(date),
        amount,
        _safeText(category),
        _safeText(description),
        _safeText(paidBy),
        _safeText(paymentMethod),
        _safeText(notes),
        _safeText(createdBy),
        createdAt.toUtc().toIso8601String(),
        updatedAt.toUtc().toIso8601String(),
      ];

  /// Parses a row read with valueRenderOption=UNFORMATTED_VALUE and
  /// dateTimeRenderOption=SERIAL_NUMBER. Returns null for blank/invalid rows.
  ///
  /// Rows typed directly into Google Sheets may lack an ID; pass [fallbackId]
  /// to accept them (the caller writes the ID back).
  static Expense? fromRow(List<Object?> row, {String? fallbackId}) {
    String s(int i) => i < row.length && row[i] != null ? row[i].toString() : '';
    final id = s(0).trim().isEmpty ? (fallbackId ?? '') : s(0).trim();
    if (id.isEmpty) return null;
    final date = parseCellDate(row.length > 1 ? row[1] : null);
    if (date == null) return null;
    final amount = parseCellNumber(row.length > 2 ? row[2] : null);
    if (amount == null) return null;
    return Expense(
      id: id,
      date: date,
      amount: amount,
      category: s(3).isEmpty ? 'Other' : s(3),
      description: s(4),
      paidBy: s(5),
      paymentMethod: s(6).isEmpty ? 'Other' : s(6),
      notes: s(7),
      createdBy: s(8),
      createdAt: DateTime.tryParse(s(9))?.toLocal(),
      updatedAt: DateTime.tryParse(s(10))?.toLocal(),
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
