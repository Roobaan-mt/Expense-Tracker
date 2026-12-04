import 'package:intl/intl.dart';

class Currencies {
  static const Map<String, String> names = {
    'INR': 'Indian Rupee',
    'USD': 'US Dollar',
    'EUR': 'Euro',
    'GBP': 'British Pound',
    'AED': 'UAE Dirham',
    'AUD': 'Australian Dollar',
    'CAD': 'Canadian Dollar',
    'SGD': 'Singapore Dollar',
    'JPY': 'Japanese Yen',
    'CNY': 'Chinese Yuan',
    'CHF': 'Swiss Franc',
    'SAR': 'Saudi Riyal',
    'NZD': 'New Zealand Dollar',
    'ZAR': 'South African Rand',
    'BDT': 'Bangladeshi Taka',
    'LKR': 'Sri Lankan Rupee',
    'NPR': 'Nepalese Rupee',
    'PKR': 'Pakistani Rupee',
  };

  static String symbol(String code) => NumberFormat.simpleCurrency(name: code).currencySymbol;
}

/// Money formatting for a spreadsheet's currency.
class Money {
  Money(this.currency)
      : _full = NumberFormat.currency(
          locale: currency == 'INR' ? 'en_IN' : 'en_US',
          name: currency,
          symbol: Currencies.symbol(currency),
          decimalDigits: currency == 'JPY' ? 0 : 2,
        ),
        _compact = NumberFormat.compactCurrency(
          locale: currency == 'INR' ? 'en_IN' : 'en_US',
          symbol: Currencies.symbol(currency),
          decimalDigits: 1,
        );

  final String currency;
  final NumberFormat _full;
  final NumberFormat _compact;

  String format(double v) {
    final s = _full.format(v);
    // Drop ".00" for whole amounts to keep the UI clean.
    return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
  }

  String compact(double v) => v.abs() < 1000 ? format(v.roundToDouble()) : _compact.format(v);

  String get symbol => Currencies.symbol(currency);
}

class Dates {
  static final _day = DateFormat('d MMM yyyy');
  static final _dayShort = DateFormat('d MMM');
  static final _weekday = DateFormat('EEE, d MMM yyyy');
  static final _month = DateFormat('MMMM yyyy');
  static final _monthShort = DateFormat('MMM');
  static final _monthYearShort = DateFormat("MMM ''yy");

  static String day(DateTime d) => _day.format(d);
  static String dayShort(DateTime d) => _dayShort.format(d);
  static String weekday(DateTime d) => _weekday.format(d);
  static String month(DateTime d) => _month.format(d);
  static String monthShort(DateTime d) => _monthShort.format(d);
  static String monthYearShort(DateTime d) => _monthYearShort.format(d);

  static DateTime today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  /// "Today", "Yesterday" or a date.
  static String relative(DateTime d) {
    final t = today();
    final diff = t.difference(DateTime(d.year, d.month, d.day)).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    if (diff > 1 && diff < 7) return DateFormat('EEEE').format(d);
    return d.year == t.year ? dayShort(d) : day(d);
  }

  static String ago(DateTime? d) {
    if (d == null) return '';
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes} min ago';
    if (diff.inDays < 1) return '${diff.inHours} h ago';
    if (diff.inDays < 7) return '${diff.inDays} d ago';
    return day(d);
  }
}
