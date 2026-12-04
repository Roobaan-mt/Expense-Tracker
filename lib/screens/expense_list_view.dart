import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../models/expense.dart';
import '../models/sheet_models.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';
import 'expense_details_screen.dart';

enum ExpenseSort { newest, oldest, highest, lowest }

extension on ExpenseSort {
  String get label => switch (this) {
        ExpenseSort.newest => 'Newest first',
        ExpenseSort.oldest => 'Oldest first',
        ExpenseSort.highest => 'Highest amount',
        ExpenseSort.lowest => 'Lowest amount',
      };
}

class ExpenseQuery {
  const ExpenseQuery({
    this.search = '',
    this.categories = const {},
    this.subcategories = const {},
    this.methods = const {},
    this.payers = const {},
    this.range,
    this.sort = ExpenseSort.newest,
  });

  final String search;
  final Set<String> categories;

  /// Selected "Category › Subcategory" paths.
  final Set<String> subcategories;
  final Set<String> methods;
  final Set<String> payers;
  final DateTimeRange? range;
  final ExpenseSort sort;

  int get activeFilters =>
      (categories.isNotEmpty ? 1 : 0) +
      (subcategories.isNotEmpty ? 1 : 0) +
      (methods.isNotEmpty ? 1 : 0) +
      (payers.isNotEmpty ? 1 : 0) +
      (range != null ? 1 : 0);

  ExpenseQuery copyWith({
    String? search,
    Set<String>? categories,
    Set<String>? subcategories,
    Set<String>? methods,
    Set<String>? payers,
    DateTimeRange? range,
    bool clearRange = false,
    ExpenseSort? sort,
  }) =>
      ExpenseQuery(
        search: search ?? this.search,
        categories: categories ?? this.categories,
        subcategories: subcategories ?? this.subcategories,
        methods: methods ?? this.methods,
        payers: payers ?? this.payers,
        range: clearRange ? null : (range ?? this.range),
        sort: sort ?? this.sort,
      );

  List<Expense> apply(List<Expense> all) {
    final q = search.trim().toLowerCase();
    final list = all.where((e) {
      if (categories.isNotEmpty && !categories.contains(e.category)) return false;
      if (subcategories.isNotEmpty && !subcategories.contains(e.categoryPath)) return false;
      if (methods.isNotEmpty && !methods.contains(e.paymentMethod)) return false;
      if (payers.isNotEmpty && !payers.contains(e.paidBy)) return false;
      if (range != null && (e.date.isBefore(range!.start) || e.date.isAfter(range!.end))) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = '${e.description} ${e.category} ${e.subcategory} ${e.notes} ${e.paidBy} '
                '${e.paymentMethod} ${e.amount.toStringAsFixed(2)}'
            .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
    switch (sort) {
      case ExpenseSort.newest:
        list.sort((a, b) {
          final c = b.date.compareTo(a.date);
          return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
        });
      case ExpenseSort.oldest:
        list.sort((a, b) {
          final c = a.date.compareTo(b.date);
          return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
        });
      case ExpenseSort.highest:
        list.sort((a, b) => b.amount.compareTo(a.amount));
      case ExpenseSort.lowest:
        list.sort((a, b) => a.amount.compareTo(b.amount));
    }
    return list;
  }
}

class ExpenseListView extends StatefulWidget {
  const ExpenseListView({super.key, required this.query});
  final ValueNotifier<ExpenseQuery> query;

  @override
  State<ExpenseListView> createState() => _ExpenseListViewState();
}

class _ExpenseListViewState extends State<ExpenseListView> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  ExpenseQuery get q => widget.query.value;
  set q(ExpenseQuery v) => widget.query.value = v;

  @override
  Widget build(BuildContext context) {
    final sheet = context.watch<SheetController>();
    final money = Money(sheet.meta.currency);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return ValueListenableBuilder<ExpenseQuery>(
      valueListenable: widget.query,
      builder: (context, query, _) {
        final list = query.apply(sheet.expenses);
        final total = list.fold<double>(0, (s, e) => s + e.amount);
        final byMonth = query.sort == ExpenseSort.newest || query.sort == ExpenseSort.oldest;

        final items = <Widget>[];
        String? lastMonth;
        for (var i = 0; i < list.length; i++) {
          final e = list[i];
          if (byMonth && e.monthKey != lastMonth) {
            lastMonth = e.monthKey;
            final monthTotal = list
                .where((x) => x.monthKey == e.monthKey)
                .fold<double>(0, (s, x) => s + x.amount);
            items.add(Padding(
              padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
              child: Row(children: [
                Expanded(child: Text(e.monthKey, style: t.titleSmall)),
                Text(money.format(monthTotal),
                    style: t.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
              ]),
            ));
          }
          items.add(ExpenseTile(
            key: ValueKey(e.id),
            hero: true,
            expense: e,
            category: sheet.categories.resolve(e.category),
            money: money,
            onTap: () => openExpense(context, e),
          ));
        }

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TextField(
                controller: _search.text == query.search
                    ? _search
                    : (_search..text = query.search),
                decoration: InputDecoration(
                  hintText: 'Search expenses',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: query.search.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => q = q.copyWith(search: ''),
                        ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onChanged: (v) => q = q.copyWith(search: v),
              ),
            ),
            SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                children: [
                  _chip(
                    context,
                    icon: Icons.sort_rounded,
                    label: query.sort.label,
                    selected: query.sort != ExpenseSort.newest,
                    onTap: () => _pickSort(context),
                  ),
                  _chip(
                    context,
                    icon: Icons.category_rounded,
                    label: query.categories.isEmpty
                        ? 'Category'
                        : query.categories.length == 1
                            ? query.categories.first
                            : '${query.categories.length} categories',
                    selected: query.categories.isNotEmpty,
                    onTap: () async {
                      final r = await _multiPick(
                        context,
                        'Categories',
                        sheet.categories.all.map((c) => c.name).toList()
                          ..addAll(sheet.expenses
                              .map((e) => e.category)
                              .where((c) => !sheet.categories.all.any((d) => d.name == c))
                              .toSet()),
                        query.categories,
                        icon: (n) => sheet.categories.resolve(n).icon,
                      );
                      if (r != null) {
                        q = q.copyWith(
                          categories: r,
                          subcategories: r.isEmpty
                              ? q.subcategories
                              : q.subcategories.where((p) => r.contains(p.split(' › ').first)).toSet(),
                        );
                      }
                    },
                  ),
                  _chip(
                    context,
                    icon: Icons.account_tree_rounded,
                    label: query.subcategories.isEmpty
                        ? 'Subcategory'
                        : query.subcategories.length == 1
                            ? query.subcategories.first.split(' › ').last
                            : '${query.subcategories.length} subcategories',
                    selected: query.subcategories.isNotEmpty,
                    onTap: () async {
                      // Subcategories of the chosen categories, or of all of them.
                      final paths = <String>{
                        for (final c in sheet.categories.all)
                          if (query.categories.isEmpty || query.categories.contains(c.name))
                            for (final sub in c.subcategories) '${c.name} › $sub',
                        for (final e in sheet.expenses)
                          if (e.subcategory.isNotEmpty &&
                              (query.categories.isEmpty || query.categories.contains(e.category)))
                            e.categoryPath,
                      }.toList();
                      final r = await _multiPick(
                        context,
                        'Subcategories',
                        paths,
                        query.subcategories,
                        icon: (p) => sheet.categories.resolve(p.split(' › ').first).icon,
                      );
                      if (r != null) q = q.copyWith(subcategories: r);
                    },
                  ),
                  _chip(
                    context,
                    icon: Icons.date_range_rounded,
                    label: query.range == null
                        ? 'Date'
                        : '${Dates.dayShort(query.range!.start)} – ${Dates.dayShort(query.range!.end)}',
                    selected: query.range != null,
                    onTap: () async {
                      final r = await showDateRangePicker(
                        context: context,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(DateTime.now().year + 1, 12, 31),
                        initialDateRange: query.range,
                      );
                      if (r != null) q = q.copyWith(range: r);
                    },
                  ),
                  _chip(
                    context,
                    icon: Icons.payments_rounded,
                    label: query.methods.isEmpty ? 'Payment' : query.methods.join(', '),
                    selected: query.methods.isNotEmpty,
                    onTap: () async {
                      final r = await _multiPick(
                          context, 'Payment method', PaymentMethods.all, query.methods,
                          icon: PaymentMethods.icon);
                      if (r != null) q = q.copyWith(methods: r);
                    },
                  ),
                  _chip(
                    context,
                    icon: Icons.person_rounded,
                    label: query.payers.isEmpty ? 'Paid by' : query.payers.join(', '),
                    selected: query.payers.isNotEmpty,
                    onTap: () async {
                      final r = await _multiPick(
                          context, 'Paid by', sheet.payers, query.payers);
                      if (r != null) q = q.copyWith(payers: r);
                    },
                  ),
                  if (query.activeFilters > 0)
                    TextButton(
                      onPressed: () => q = ExpenseQuery(search: query.search, sort: query.sort),
                      child: const Text('Clear'),
                    ),
                ],
              ),
            ),
            if (sheet.expenses.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Row(children: [
                  Expanded(
                    child: Text('${list.length} expense${list.length == 1 ? '' : 's'}',
                        overflow: TextOverflow.ellipsis,
                        style: t.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                  Flexible(
                    child: Text('Total ${money.format(total)}',
                        overflow: TextOverflow.ellipsis,
                        style: t.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: sheet.load,
                child: list.isEmpty
                    ? LayoutBuilder(
                        builder: (_, c) => SingleChildScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          child: SizedBox(
                            height: c.maxHeight,
                            child: sheet.expenses.isEmpty
                                ? EmptyState(
                                    icon: Icons.receipt_long_rounded,
                                    title: 'No expenses yet',
                                    message: sheet.canEdit
                                        ? 'Tap "Add expense" to record your first one.'
                                        : 'Expenses added by collaborators will show up here.',
                                  )
                                : const EmptyState(
                                    icon: Icons.search_off_rounded,
                                    title: 'No matches',
                                    message: 'Try a different search or clear the filters.',
                                  ),
                          ),
                        ),
                      )
                    : ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 110),
                        children: items,
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _chip(BuildContext context,
      {required IconData icon,
      required String label,
      required bool selected,
      required VoidCallback onTap}) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilterChip(
        avatar: Icon(icon, size: 16),
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 160),
          child: Text(label, overflow: TextOverflow.ellipsis),
        ),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => onTap(),
      ),
    );
  }

  Future<void> _pickSort(BuildContext context) async {
    final r = await showModalBottomSheet<ExpenseSort>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final s in ExpenseSort.values)
            ListTile(
              title: Text(s.label),
              trailing: q.sort == s ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.pop(c, s),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (r != null) q = q.copyWith(sort: r);
  }

  Future<Set<String>?> _multiPick(
    BuildContext context,
    String title,
    List<String> options,
    Set<String> selected, {
    IconData Function(String)? icon,
  }) {
    final current = {...selected};
    return showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setState) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.75),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 12, 4),
                child: Row(children: [
                  Expanded(child: Text(title, style: Theme.of(c).textTheme.titleMedium)),
                  TextButton(
                    onPressed: () => setState(current.clear),
                    child: const Text('Clear'),
                  ),
                ]),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final o in options)
                      CheckboxListTile(
                        value: current.contains(o),
                        secondary: icon == null ? null : Icon(icon(o)),
                        title: Text(o),
                        onChanged: (v) => setState(() => v! ? current.add(o) : current.remove(o)),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(c, current),
                    child: const Text('Apply'),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
