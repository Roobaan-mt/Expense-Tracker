import 'package:flutter/material.dart';

/// Visual definition of an expense category.
class CategoryDef {
  const CategoryDef({
    required this.name,
    required this.iconKey,
    required this.color,
    this.isCustom = false,
  });

  final String name;
  final String iconKey;
  final Color color;
  final bool isCustom;

  IconData get icon => categoryIcons[iconKey] ?? Icons.label_rounded;

  String get colorHex =>
      '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

  static Color parseHex(String hex) {
    final h = hex.replaceAll('#', '').trim();
    final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
    return v == null ? const Color(0xFF78909C) : Color(v);
  }
}

/// Icons a user can choose for custom categories (also used by defaults).
const Map<String, IconData> categoryIcons = {
  'restaurant': Icons.restaurant_rounded,
  'grocery': Icons.local_grocery_store_rounded,
  'bus': Icons.directions_bus_rounded,
  'fuel': Icons.local_gas_station_rounded,
  'shopping': Icons.shopping_bag_rounded,
  'health': Icons.medical_services_rounded,
  'bolt': Icons.bolt_rounded,
  'home': Icons.home_rounded,
  'school': Icons.school_rounded,
  'movie': Icons.movie_rounded,
  'flight': Icons.flight_takeoff_rounded,
  'spa': Icons.spa_rounded,
  'chair': Icons.chair_rounded,
  'trending': Icons.trending_up_rounded,
  'gift': Icons.card_giftcard_rounded,
  'more': Icons.more_horiz_rounded,
  'pets': Icons.pets_rounded,
  'fitness': Icons.fitness_center_rounded,
  'phone': Icons.smartphone_rounded,
  'wifi': Icons.wifi_rounded,
  'car': Icons.directions_car_rounded,
  'coffee': Icons.local_cafe_rounded,
  'baby': Icons.child_friendly_rounded,
  'insurance': Icons.shield_rounded,
  'subscription': Icons.subscriptions_rounded,
  'tools': Icons.build_rounded,
  'charity': Icons.volunteer_activism_rounded,
  'loan': Icons.request_quote_rounded,
  'untallied': Icons.help_outline_rounded,
  'meat': Icons.set_meal_rounded,
  'tag': Icons.label_rounded,
};

/// Spending that could not be accounted for when a month was tallied.
const String untalliedCategory = 'Untallied';

const List<CategoryDef> defaultCategories = [
  CategoryDef(name: 'Food and Dining', iconKey: 'restaurant', color: Color(0xFFFF7043)),
  CategoryDef(name: 'Groceries', iconKey: 'grocery', color: Color(0xFF66BB6A)),
  CategoryDef(name: 'Meat', iconKey: 'meat', color: Color(0xFFD84315)),
  CategoryDef(name: 'Transportation', iconKey: 'bus', color: Color(0xFF42A5F5)),
  CategoryDef(name: 'Fuel', iconKey: 'fuel', color: Color(0xFF8D6E63)),
  CategoryDef(name: 'Shopping', iconKey: 'shopping', color: Color(0xFFEC407A)),
  CategoryDef(name: 'Healthcare', iconKey: 'health', color: Color(0xFFEF5350)),
  CategoryDef(name: 'Bills and Utilities', iconKey: 'bolt', color: Color(0xFFFFCA28)),
  CategoryDef(name: 'Rent', iconKey: 'home', color: Color(0xFF5C6BC0)),
  CategoryDef(name: 'Education', iconKey: 'school', color: Color(0xFF26A69A)),
  CategoryDef(name: 'Entertainment', iconKey: 'movie', color: Color(0xFFAB47BC)),
  CategoryDef(name: 'Travel', iconKey: 'flight', color: Color(0xFF29B6F6)),
  CategoryDef(name: 'Personal Care', iconKey: 'spa', color: Color(0xFFF48FB1)),
  CategoryDef(name: 'Household', iconKey: 'chair', color: Color(0xFFA1887F)),
  CategoryDef(name: 'Investments', iconKey: 'trending', color: Color(0xFF00897B)),
  CategoryDef(name: 'Gifts', iconKey: 'gift', color: Color(0xFFFF8A65)),
  CategoryDef(name: 'Donations', iconKey: 'charity', color: Color(0xFFE57373)),
  CategoryDef(name: untalliedCategory, iconKey: 'untallied', color: Color(0xFF9E9E9E)),
  CategoryDef(name: 'Other', iconKey: 'more', color: Color(0xFF78909C)),
];

/// Palette offered when creating a custom category.
const List<Color> customCategoryColors = [
  Color(0xFFEF5350), Color(0xFFEC407A), Color(0xFFAB47BC), Color(0xFF7E57C2),
  Color(0xFF5C6BC0), Color(0xFF42A5F5), Color(0xFF26C6DA), Color(0xFF26A69A),
  Color(0xFF66BB6A), Color(0xFF9CCC65), Color(0xFFFFCA28), Color(0xFFFFA726),
  Color(0xFF8D6E63), Color(0xFF78909C),
];

/// Resolves category names to their visual definitions, including the
/// spreadsheet's custom categories.
class CategoryCatalog {
  CategoryCatalog(List<CategoryDef> custom)
      : all = [
          ...defaultCategories.where((d) => d.name != 'Other'),
          ...custom,
          defaultCategories.last,
        ];

  final List<CategoryDef> all;

  CategoryDef resolve(String name) {
    for (final c in all) {
      if (c.name.toLowerCase() == name.toLowerCase()) return c;
    }
    // Unknown names (e.g. typed directly into the sheet) get a stable colour.
    final color = customCategoryColors[name.hashCode.abs() % customCategoryColors.length];
    return CategoryDef(name: name, iconKey: 'tag', color: color, isCustom: true);
  }
}
