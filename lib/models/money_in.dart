import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'expense.dart';

/// Money available to spend: an opening balance, income, or borrowed money.
/// Stored as one row in the spreadsheet's `Money In` tab.
class MoneyIn {
  MoneyIn({
    required this.id,
    required this.date,
    required this.amount,
    required this.type,
    this.description = '',
    this.account = '',
    this.notes = '',
    this.createdBy = '',
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;

  /// Date only. The month it counts towards is derived from this.
  final DateTime date;
  final double amount;
  final String type;
  final String description;

  /// Optional: where the money is (a bank account, "Cash in hand", …).
  final String account;
  final String notes;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  static const String openingBalance = 'Opening balance';
  static const String income = 'Salary / Income';
  static const String borrowed = 'Borrowed';
  static const String other = 'Other';
  static const List<String> types = [openingBalance, income, borrowed, other];

  static IconData icon(String type) => switch (type) {
        openingBalance => Icons.account_balance_rounded,
        income => Icons.payments_rounded,
        borrowed => Icons.handshake_rounded,
        _ => Icons.add_card_rounded,
      };

  /// Tab layout: title rows 1–2, header on row 4, entries from row 5.
  /// Columns A–F are for people; G–J are bookkeeping (hidden).
  static const List<String> headers = [
    'Date',
    'Type',
    'Description',
    'Account',
    'Amount',
    'Notes',
    'ID',
    'Created By',
    'Created At',
    'Updated At',
  ];

  static const int colDate = 0, colType = 1, colDescription = 2, colAccount = 3,
      colAmount = 4, colNotes = 5, colId = 6;
  static const String letterDate = 'A', letterType = 'B', letterAccount = 'D',
      letterAmount = 'E', letterId = 'G';

  String get monthKey => Expense.monthTitle(date);

  /// What to show as the entry's name.
  String get title => description.isNotEmpty ? description : type;

  MoneyIn copyWith({
    DateTime? date,
    double? amount,
    String? type,
    String? description,
    String? account,
    String? notes,
    DateTime? updatedAt,
  }) =>
      MoneyIn(
        id: id,
        date: date ?? this.date,
        amount: amount ?? this.amount,
        type: type ?? this.type,
        description: description ?? this.description,
        account: account ?? this.account,
        notes: notes ?? this.notes,
        createdBy: createdBy,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  /// Values written to the sheet with valueInputOption=USER_ENTERED.
  List<Object> toRow() => [
        DateFormat('yyyy-MM-dd').format(date),
        _safe(type),
        _safe(description),
        _safe(account),
        amount,
        _safe(notes),
        id,
        _safe(createdBy),
        createdAt.toUtc().toIso8601String(),
        updatedAt.toUtc().toIso8601String(),
      ];

  /// Parses a row read with UNFORMATTED_VALUE / SERIAL_NUMBER rendering.
  static MoneyIn? fromRow(List<Object?> row, {String? fallbackId}) {
    String s(int i) => i < row.length && row[i] != null ? row[i].toString() : '';
    final id = s(colId).trim().isEmpty ? (fallbackId ?? '') : s(colId).trim();
    if (id.isEmpty) return null;
    final date = Expense.parseCellDate(row.length > colDate ? row[colDate] : null);
    final amount = Expense.parseCellNumber(row.length > colAmount ? row[colAmount] : null);
    if (date == null || amount == null) return null;
    return MoneyIn(
      id: id,
      date: date,
      amount: amount,
      type: s(colType).isEmpty ? other : s(colType),
      description: s(colDescription),
      account: s(colAccount),
      notes: s(colNotes),
      createdBy: s(7),
      createdAt: DateTime.tryParse(s(8))?.toLocal(),
      updatedAt: DateTime.tryParse(s(9))?.toLocal(),
    );
  }

  /// Prevents user text from being interpreted as a formula.
  static String _safe(String v) {
    if (v.isEmpty) return v;
    const risky = ['=', '+', '-', '@'];
    return risky.contains(v[0]) ? "'$v" : v;
  }
}
