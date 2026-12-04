import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../state/controllers.dart';
import '../widgets/common.dart';

class CreateSheetScreen extends StatefulWidget {
  const CreateSheetScreen({super.key});

  @override
  State<CreateSheetScreen> createState() => _CreateSheetScreenState();
}

class _CreateSheetScreenState extends State<CreateSheetScreen> {
  final _name = TextEditingController();
  late String _currency = context.read<SettingsController>().defaultCurrency;
  bool _saving = false;

  static const _suggestions = <(String, IconData)>[
    ('Personal Expenses', Icons.person_rounded),
    ('Family Expenses', Icons.family_restroom_rounded),
    ('Trip Expenses', Icons.luggage_rounded),
    ('Office Expenses', Icons.work_rounded),
    ('Home Renovation', Icons.handyman_rounded),
    ('Roommates', Icons.groups_rounded),
  ];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showSnack(context, 'Give your spreadsheet a name', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final s = await context.read<HomeController>().create(name, _currency);
      if (mounted) Navigator.pop(context, s);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('New spreadsheet')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Text('Name', style: t.labelLarge),
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            style: t.titleMedium,
            decoration: const InputDecoration(
              hintText: 'e.g. Family Expenses',
              prefixIcon: Icon(Icons.table_chart_rounded),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _create(),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in _suggestions)
                ChoiceChip(
                  avatar: Icon(s.$2, size: 18),
                  label: Text(s.$1),
                  selected: _name.text == s.$1,
                  onSelected: (_) => setState(() => _name.text = s.$1),
                ),
            ],
          ),
          const SizedBox(height: 28),
          Text('Currency', style: t.labelLarge),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _currency,
            isExpanded: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.currency_exchange_rounded)),
            items: [
              for (final e in Currencies.names.entries)
                DropdownMenuItem(
                  value: e.key,
                  child: Text('${Currencies.symbol(e.key)}  ${e.key} — ${e.value}'),
                ),
            ],
            onChanged: (v) => setState(() => _currency = v ?? _currency),
          ),
          const SizedBox(height: 28),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.cloud_done_rounded, color: scheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'A Google Sheet is created in your Drive with a Dashboard tab. '
                    'Monthly tabs are added automatically as you record expenses.',
                    style: t.bodySmall?.copyWith(color: scheme.onPrimaryContainer),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: FilledButton(
            onPressed: _saving ? null : _create,
            child: _saving
                ? const SizedBox(
                    width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : const Text('Create spreadsheet'),
          ),
        ),
      ),
    );
  }
}
