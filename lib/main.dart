import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/theme.dart';
import 'screens/home_screen.dart';
import 'screens/welcome_screen.dart';
import 'services/auth_service.dart';
import 'state/controllers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = SettingsController();
  await settings.load();
  final auth = AuthService();
  auth.init();
  runApp(ExpenseApp(settings: settings, auth: auth));
}

class ExpenseApp extends StatelessWidget {
  const ExpenseApp({super.key, required this.settings, required this.auth});
  final SettingsController settings;
  final AuthService auth;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider(create: (_) => Session(auth)),
      ],
      child: Consumer<SettingsController>(
        builder: (context, s, _) => MaterialApp(
          title: 'Expense Tracker',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: s.themeMode,
          home: const AppRoot(),
        ),
      ),
    );
  }
}

/// Chooses between the welcome flow and the signed-in app.
class AppRoot extends StatelessWidget {
  const AppRoot({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final backend = context.watch<Session>().backend;
    final Widget child = switch (auth.status) {
      AuthStatus.initializing => const _Splash(),
      AuthStatus.signedOut || AuthStatus.needsAuthorization => const WelcomeScreen(),
      AuthStatus.signedIn || AuthStatus.demo => backend == null
          ? const _Splash()
          : ChangeNotifierProvider(
              key: ValueKey(backend),
              create: (_) => HomeController(backend),
              child: const HomeScreen(),
            ),
    };
    return AnimatedSwitcher(duration: const Duration(milliseconds: 350), child: child);
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const AppLogo(size: 72),
          const SizedBox(height: 24),
          SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: scheme.primary),
          ),
        ]),
      ),
    );
  }
}
