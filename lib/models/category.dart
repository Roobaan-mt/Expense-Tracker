import 'package:flutter/material.dart';

/// Visual definition of an expense category, with its subcategories.
class CategoryDef {
  const CategoryDef({
    required this.name,
    required this.iconKey,
    required this.color,
    this.subcategories = const [],
    this.isCustom = false,
  });

  final String name;
  final String iconKey;
  final Color color;
  final List<String> subcategories;
  final bool isCustom;

  IconData get icon => categoryIcons[iconKey] ?? Icons.label_rounded;

  String get colorHex =>
      '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

  static Color parseHex(String hex) {
    final h = hex.replaceAll('#', '').trim();
    final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
    return v == null ? const Color(0xFF78909C) : Color(v);
  }

  CategoryDef withSubcategories(List<String> subs) => CategoryDef(
        name: name,
        iconKey: iconKey,
        color: color,
        subcategories: subs,
        isCustom: isCustom,
      );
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
  'festival': Icons.celebration_rounded,
  'family': Icons.family_restroom_rounded,
  'tag': Icons.label_rounded,
};

/// Spending that could not be accounted for when a month was tallied.
const String untalliedCategory = 'Untallied';

const List<CategoryDef> defaultCategories = [
  CategoryDef(
    name: 'Groceries',
    iconKey: 'grocery',
    color: Color(0xFF66BB6A),
    subcategories: ['Vegetables', 'Fruits', 'Meat', 'Eggs', 'Milk', 'Dairy', 'Provisions'],
  ),
  CategoryDef(
    name: 'Food and Dining',
    iconKey: 'restaurant',
    color: Color(0xFFFF7043),
    subcategories: ['Hotel / Restaurant', 'Snacks', 'Bakery', 'Tea & Coffee', 'Food delivery'],
  ),
  CategoryDef(
    name: 'Transportation',
    iconKey: 'bus',
    color: Color(0xFF42A5F5),
    subcategories: ['Auto / Cab', 'Bus', 'Train', 'Fuel', 'Parking', 'Vehicle maintenance'],
  ),
  CategoryDef(
    name: 'Bills and Utilities',
    iconKey: 'bolt',
    color: Color(0xFFFFCA28),
    subcategories: ['Electricity', 'Gas cylinder', 'Wifi / Internet', 'Mobile recharge', 'Water'],
  ),
  CategoryDef(
    name: 'Housing',
    iconKey: 'home',
    color: Color(0xFF5C6BC0),
    subcategories: ['Rent', 'Maintenance', 'Household items'],
  ),
  CategoryDef(
    name: 'Healthcare',
    iconKey: 'health',
    color: Color(0xFFEF5350),
    subcategories: ['Hospital', 'Medicine', 'Tests'],
  ),
  CategoryDef(
    name: 'Shopping',
    iconKey: 'shopping',
    color: Color(0xFFEC407A),
    subcategories: ['Clothes', 'Jewellery', 'Electronics', 'Baby items'],
  ),
  CategoryDef(
    name: 'Personal Care',
    iconKey: 'spa',
    color: Color(0xFFF48FB1),
    subcategories: ['Haircut / Salon', 'Gym', 'Cosmetics'],
  ),
  CategoryDef(
    name: 'Entertainment',
    iconKey: 'movie',
    color: Color(0xFFAB47BC),
    subcategories: ['Movies', 'Subscriptions', 'Sports'],
  ),
  CategoryDef(
    name: 'Travel',
    iconKey: 'flight',
    color: Color(0xFF29B6F6),
    subcategories: ['Tickets', 'Stay', 'Trips'],
  ),
  CategoryDef(
    name: 'Education',
    iconKey: 'school',
    color: Color(0xFF26A69A),
    subcategories: ['Fees', 'Books', 'Stationery'],
  ),
  CategoryDef(
    name: 'Loans & EMI',
    iconKey: 'loan',
    color: Color(0xFF7E57C2),
    subcategories: ['Personal loan', 'Gold loan', 'Phone EMI', 'Group loan'],
  ),
  CategoryDef(
    name: 'Investments',
    iconKey: 'trending',
    color: Color(0xFF00897B),
    subcategories: ['Mutual fund', 'Gold scheme', 'Savings fund'],
  ),
  CategoryDef(
    name: 'Festival',
    iconKey: 'festival',
    color: Color(0xFFFFB300),
    subcategories: ['Crackers', 'Decorations', 'Pooja items'],
  ),
  CategoryDef(
    name: 'Family & Transfers',
    iconKey: 'family',
    color: Color(0xFF7986CB),
    subcategories: ['Given to family', 'Sent to friend'],
  ),
  CategoryDef(
    name: 'Donations',
    iconKey: 'charity',
    color: Color(0xFFE57373),
    subcategories: ['Temple', 'Charity'],
  ),
  CategoryDef(name: 'Gifts', iconKey: 'gift', color: Color(0xFFFF8A65)),
  CategoryDef(name: untalliedCategory, iconKey: 'untallied', color: Color(0xFF9E9E9E)),
  CategoryDef(name: 'Other', iconKey: 'more', color: Color(0xFF78909C)),
];

/// Categories that became subcategories: old name -> (category, subcategory).
const Map<String, (String, String)> legacyCategories = {
  'Meat': ('Groceries', 'Meat'),
  'Fuel': ('Transportation', 'Fuel'),
  'Rent': ('Housing', 'Rent'),
  'Household': ('Housing', 'Household items'),
  'Trips': ('Travel', 'Trips'),
};

/// Used once, when a spreadsheet without subcategories is converted: a
/// description that names a common item fills in its subcategory.
/// Keys are lower-case descriptions; values are (category, subcategory).
const Map<String, (String, String)> _descriptionHints = {
  'chicken': ('Groceries', 'Meat'),
  'fish': ('Groceries', 'Meat'),
  'mutton': ('Groceries', 'Meat'),
  'egg': ('Groceries', 'Eggs'),
  'eggs': ('Groceries', 'Eggs'),
  'curd': ('Groceries', 'Dairy'),
  'vegetables': ('Groceries', 'Vegetables'),
  'fruits': ('Groceries', 'Fruits'),
  'milk': ('Groceries', 'Milk'),
  'milk packet': ('Groceries', 'Milk'),
  'grocery': ('Groceries', 'Provisions'),
  'groceries': ('Groceries', 'Provisions'),
  'grocery (in hand)': ('Groceries', 'Provisions'),
  'snacks': ('Food and Dining', 'Snacks'),
  'bakery': ('Food and Dining', 'Bakery'),
  'food': ('Food and Dining', 'Hotel / Restaurant'),
  'hotel food': ('Food and Dining', 'Hotel / Restaurant'),
  'grill chicken': ('Food and Dining', 'Hotel / Restaurant'),
  'auto': ('Transportation', 'Auto / Cab'),
  'cab': ('Transportation', 'Auto / Cab'),
  'parking': ('Transportation', 'Parking'),
  'petrol': ('Transportation', 'Fuel'),
  'petrol (in hand)': ('Transportation', 'Fuel'),
  'bike tyre': ('Transportation', 'Vehicle maintenance'),
  'bike tyre air': ('Transportation', 'Vehicle maintenance'),
  'gas cylinder': ('Bills and Utilities', 'Gas cylinder'),
  'cylinder': ('Bills and Utilities', 'Gas cylinder'),
  'wifi': ('Bills and Utilities', 'Wifi / Internet'),
  'wifi recharge': ('Bills and Utilities', 'Wifi / Internet'),
  'mobile recharge': ('Bills and Utilities', 'Mobile recharge'),
  'electricity bill': ('Bills and Utilities', 'Electricity'),
  'rent': ('Housing', 'Rent'),
  'rent + eb': ('Housing', 'Rent'),
  'pampers': ('Shopping', 'Baby items'),
  'hospital': ('Healthcare', 'Hospital'),
  'medicine': ('Healthcare', 'Medicine'),
  'pharmacy': ('Healthcare', 'Medicine'),
  'dress': ('Shopping', 'Clothes'),
  'clothes': ('Shopping', 'Clothes'),
  'silver bangle': ('Shopping', 'Jewellery'),
  'haircut': ('Personal Care', 'Haircut / Salon'),
  'salon': ('Personal Care', 'Haircut / Salon'),
  'gym': ('Personal Care', 'Gym'),
  'hotstar subscription': ('Entertainment', 'Subscriptions'),
  'movie tickets': ('Entertainment', 'Movies'),
  'sports': ('Entertainment', 'Sports'),
  'bus ticket': ('Travel', 'Tickets'),
  'train ticket': ('Travel', 'Tickets'),
  'flight tickets': ('Travel', 'Tickets'),
  'personal loan emi': ('Loans & EMI', 'Personal loan'),
  'gold loan repayment': ('Loans & EMI', 'Gold loan'),
  'phone emi': ('Loans & EMI', 'Phone EMI'),
  'magalir loan': ('Loans & EMI', 'Group loan'),
  'mutual fund': ('Investments', 'Mutual fund'),
  'gold monthly scheme': ('Investments', 'Gold scheme'),
  'diwali fund investment': ('Investments', 'Savings fund'),
  'crackers': ('Festival', 'Crackers'),
};

/// Brings a category/subcategory pair read from an older spreadsheet up to
/// date: renamed categories are mapped, and when [infer] is set a missing
/// subcategory is filled in from a recognisable description.
(String, String) normalizeCategory(
  String category,
  String subcategory,
  String description, {
  bool infer = false,
}) {
  var cat = category;
  var sub = subcategory;
  final legacy = legacyCategories[cat];
  if (legacy != null) {
    cat = legacy.$1;
    if (sub.isEmpty) sub = legacy.$2;
  }
  if (infer && (sub.isEmpty || legacy != null)) {
    final hint = _descriptionHints[description.trim().toLowerCase()];
    // Only trust a hint that agrees with the category, or that fixes an
    // item whose category clearly moved (e.g. Pampers out of Household).
    if (hint != null && (hint.$1 == cat || legacy != null)) {
      cat = hint.$1;
      sub = hint.$2;
    }
  }
  return (cat, sub);
}

/// Palette offered when creating a custom category.
const List<Color> customCategoryColors = [
  Color(0xFFEF5350), Color(0xFFEC407A), Color(0xFFAB47BC), Color(0xFF7E57C2),
  Color(0xFF5C6BC0), Color(0xFF42A5F5), Color(0xFF26C6DA), Color(0xFF26A69A),
  Color(0xFF66BB6A), Color(0xFF9CCC65), Color(0xFFFFCA28), Color(0xFFFFA726),
  Color(0xFF8D6E63), Color(0xFF78909C),
];

/// Resolves category names to their visual definitions, including the
/// spreadsheet's custom categories and custom subcategories.
class CategoryCatalog {
  CategoryCatalog(
    List<CategoryDef> custom, [
    Map<String, List<String>> customSubcategories = const {},
  ]) : all = _build(custom, customSubcategories);

  final List<CategoryDef> all;

  static List<CategoryDef> _build(List<CategoryDef> custom, Map<String, List<String>> extra) {
    bool builtIn(String name) =>
        defaultCategories.any((d) => d.name.toLowerCase() == name.toLowerCase()) ||
        legacyCategories.containsKey(name);
    final tail = defaultCategories.where((d) => d.name == untalliedCategory || d.name == 'Other');
    final list = [
      ...defaultCategories.where((d) => !tail.contains(d)),
      // A custom category that has since become built-in is not repeated.
      ...custom.where((c) => !builtIn(c.name)),
      ...tail,
    ];
    return [
      for (final c in list)
        c.withSubcategories([
          ...c.subcategories,
          for (final s in extra[c.name] ?? const <String>[])
            if (!c.subcategories.any((x) => x.toLowerCase() == s.toLowerCase())) s,
        ]),
    ];
  }

  /// Every subcategory name, without duplicates (for the sheet's dropdown).
  List<String> get allSubcategories => {for (final c in all) ...c.subcategories}.toList();

  List<String> subcategoriesOf(String category) => resolve(category).subcategories;

  /// Whether [name] is one of the listed categories.
  bool contains(String name) => all.any((c) => c.name.toLowerCase() == name.toLowerCase());

  /// Categories and subcategories used by [entries] (category, subcategory)
  /// that are not in the catalog yet, e.g. typed directly into the sheet.
  ({List<String> categories, Map<String, List<String>> subcategories}) missingFrom(
      Iterable<(String, String)> entries) {
    final cats = <String>[];
    final subs = <String, List<String>>{};
    for (final (cat, sub) in entries) {
      final name = cat.trim();
      if (name.isEmpty || legacyCategories.containsKey(name)) continue;
      final known = contains(name);
      if (!known && !cats.any((c) => c.toLowerCase() == name.toLowerCase())) cats.add(name);
      final s = sub.trim();
      if (s.isEmpty) continue;
      final key = known ? resolve(name).name : cats.firstWhere((c) => c.toLowerCase() == name.toLowerCase());
      final listed = known ? subcategoriesOf(name) : const <String>[];
      final found = subs[key] ?? const <String>[];
      if (![...listed, ...found].any((x) => x.toLowerCase() == s.toLowerCase())) {
        subs[key] = [...found, s];
      }
    }
    return (categories: cats, subcategories: subs);
  }

  CategoryDef resolve(String name) {
    for (final c in all) {
      if (c.name.toLowerCase() == name.toLowerCase()) return c;
    }
    // Unknown names (e.g. typed directly into the sheet) get a stable colour.
    final color = customCategoryColors[name.hashCode.abs() % customCategoryColors.length];
    return CategoryDef(name: name, iconKey: 'tag', color: color, isCustom: true);
  }
}
