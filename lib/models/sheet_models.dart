import 'package:flutter/material.dart';

import 'category.dart';
import 'expense.dart';
import 'money_in.dart';

enum SheetRole { owner, editor, viewer }

extension SheetRoleX on SheetRole {
  String get label => switch (this) {
        SheetRole.owner => 'Owner',
        SheetRole.editor => 'Editor',
        SheetRole.viewer => 'Viewer',
      };

  bool get canEdit => this != SheetRole.viewer;

  /// Google Drive permission role name.
  String get driveRole => switch (this) {
        SheetRole.owner => 'owner',
        SheetRole.editor => 'writer',
        SheetRole.viewer => 'reader',
      };

  static SheetRole fromDrive(String? role) => switch (role) {
        'owner' => SheetRole.owner,
        'writer' || 'organizer' || 'fileOrganizer' => SheetRole.editor,
        _ => SheetRole.viewer,
      };

  static SheetRole parse(String? v) => SheetRole.values.firstWhere(
        (r) => r.name == v?.toLowerCase().trim(),
        orElse: () => SheetRole.editor,
      );
}

/// An expense spreadsheet as listed on the home screen.
class SheetSummary {
  const SheetSummary({
    required this.id,
    required this.name,
    required this.role,
    this.ownerName = '',
    this.ownerEmail = '',
    this.modifiedTime,
    this.isShared = false,
    this.unavailable = false,
  });

  final String id;
  final String name;
  final SheetRole role;
  final String ownerName;
  final String ownerEmail;
  final DateTime? modifiedTime;
  final bool isShared;

  /// True when the user joined this sheet but can no longer open it.
  final bool unavailable;

  bool get isOwner => role == SheetRole.owner;
  String get url => 'https://docs.google.com/spreadsheets/d/$id/edit';

  SheetSummary copyWith({String? name, SheetRole? role, bool? unavailable}) => SheetSummary(
        id: id,
        name: name ?? this.name,
        role: role ?? this.role,
        ownerName: ownerName,
        ownerEmail: ownerEmail,
        modifiedTime: modifiedTime,
        isShared: isShared,
        unavailable: unavailable ?? this.unavailable,
      );
}

class Member {
  const Member({
    required this.email,
    required this.role,
    this.name = '',
    this.permissionId,
    this.photoUrl,
  });

  final String email;
  final SheetRole role;
  final String name;
  final String? permissionId;
  final String? photoUrl;

  String get displayName => name.isNotEmpty ? name : email.split('@').first;
}

/// Per-spreadsheet settings stored in the hidden `_Meta` tab.
class SheetMeta {
  const SheetMeta({
    this.currency = 'INR',
    this.customCategories = const [],
    this.members = const [],
    this.ownerEmail = '',
    this.layoutVersion = 0,
    this.customSubcategories = const {},
  });

  /// Subcategories people added, by category name.
  final Map<String, List<String>> customSubcategories;

  final String currency;

  /// Version of the spreadsheet formatting last applied (see GoogleBackend).
  final int layoutVersion;
  final List<CategoryDef> customCategories;

  /// Mirror of the sharing list so non-owners can see collaborators.
  final List<Member> members;
  final String ownerEmail;

  SheetMeta copyWith({
    String? currency,
    List<CategoryDef>? customCategories,
    List<Member>? members,
    String? ownerEmail,
    int? layoutVersion,
    Map<String, List<String>>? customSubcategories,
  }) =>
      SheetMeta(
        currency: currency ?? this.currency,
        customCategories: customCategories ?? this.customCategories,
        members: members ?? this.members,
        ownerEmail: ownerEmail ?? this.ownerEmail,
        layoutVersion: layoutVersion ?? this.layoutVersion,
        customSubcategories: customSubcategories ?? this.customSubcategories,
      );
}

/// Everything loaded for an open spreadsheet.
class SheetData {
  const SheetData({
    required this.summary,
    required this.meta,
    required this.expenses,
    this.moneyIn = const [],
  });

  final SheetSummary summary;
  final SheetMeta meta;
  final List<Expense> expenses;
  final List<MoneyIn> moneyIn;
}

class PaymentMethods {
  static const List<String> all = [
    'Cash',
    'UPI',
    'Credit Card',
    'Debit Card',
    'Bank Transfer',
    'Net Banking',
    'Other',
  ];

  static IconData icon(String m) => switch (m) {
        'Cash' => Icons.payments_rounded,
        'UPI' => Icons.qr_code_2_rounded,
        'Credit Card' => Icons.credit_card_rounded,
        'Debit Card' => Icons.credit_score_rounded,
        'Bank Transfer' => Icons.account_balance_rounded,
        'Net Banking' => Icons.language_rounded,
        _ => Icons.account_balance_wallet_rounded,
      };

  static Color color(String m) => switch (m) {
        'Cash' => const Color(0xFF43A047),
        'UPI' => const Color(0xFF5E35B1),
        'Credit Card' => const Color(0xFFE53935),
        'Debit Card' => const Color(0xFF1E88E5),
        'Bank Transfer' => const Color(0xFF00897B),
        'Net Banking' => const Color(0xFFFB8C00),
        _ => const Color(0xFF757575),
      };
}
