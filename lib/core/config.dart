/// Build-time configuration, supplied with --dart-define (see README).
class AppConfig {
  /// OAuth client ID of type "Web application". Required on Android.
  static const String googleServerClientId =
      String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

  /// OAuth client ID for iOS / macOS (optional on Android).
  static const String googleClientId = String.fromEnvironment('GOOGLE_CLIENT_ID');

  static bool get isConfigured => googleServerClientId.isNotEmpty || googleClientId.isNotEmpty;

  /// Marker stored in Drive appProperties to identify this app's spreadsheets.
  static const String appPropertyKey = 'expenseTrackerApp';
  static const String appPropertyValue = 'v1';

  static const String dashboardTab = 'Dashboard';
  static const String metaTab = '_Meta';
  static const String allExpensesTab = 'All Expenses';
  static const String moneyInTab = 'Money In';
}
