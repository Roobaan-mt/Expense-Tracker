import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';

class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 64});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF6366F1), Color(0xFF8B5CF6), Color(0xFFEC4899)],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF6366F1).withValues(alpha: 0.35),
            blurRadius: size * 0.4,
            offset: Offset(0, size * 0.15),
          ),
        ],
      ),
      child: Icon(Icons.account_balance_wallet_rounded, color: Colors.white, size: size * 0.5),
    );
  }
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final needsAuth = auth.status == AuthStatus.needsAuthorization;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [scheme.primaryContainer.withValues(alpha: 0.55), scheme.surface],
            stops: const [0, 0.55],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, c) => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: c.maxHeight),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 48),
                      const Center(child: AppLogo(size: 84)),
                      const SizedBox(height: 32),
                      Text('Expenses, together.',
                          textAlign: TextAlign.center, style: t.headlineLarge),
                      const SizedBox(height: 12),
                      Text(
                        'Track personal and shared spending in beautiful dashboards. '
                        'Your data lives in Google Sheets in your own Drive.',
                        textAlign: TextAlign.center,
                        style: t.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 36),
                      const _Feature(
                        icon: Icons.lock_rounded,
                        title: 'Your Drive, your data',
                        text: 'No servers in between. Uninstalling or signing out never deletes anything.',
                      ),
                      const _Feature(
                        icon: Icons.group_rounded,
                        title: 'Share with family and friends',
                        text: 'Invite people by email as editors or viewers.',
                      ),
                      const _Feature(
                        icon: Icons.insights_rounded,
                        title: 'Understand your spending',
                        text: 'Monthly, yearly and all-time dashboards with interactive charts.',
                      ),
                      const Spacer(),
                      const SizedBox(height: 24),
                      if (auth.error != null)
                        Container(
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: scheme.errorContainer,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(auth.error!,
                              style: t.bodySmall?.copyWith(color: scheme.onErrorContainer)),
                        ),
                      if (needsAuth) ...[
                        Text(
                          'Signed in as ${auth.user?.email}. Allow access to Google Sheets '
                          'and the files this app creates in your Drive.',
                          textAlign: TextAlign.center,
                          style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: auth.busy ? null : auth.authorize,
                          icon: const Icon(Icons.verified_user_rounded),
                          label: const Text('Grant access'),
                        ),
                        TextButton(onPressed: auth.signOut, child: const Text('Use another account')),
                      ] else ...[
                        FilledButton(
                          onPressed: auth.busy ? null : auth.signIn,
                          child: auth.busy
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(strokeWidth: 2.5),
                                )
                              : const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    _GoogleMark(),
                                    SizedBox(width: 12),
                                    Text('Continue with Google'),
                                  ],
                                ),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton(
                          onPressed: auth.busy ? null : auth.startDemo,
                          child: const Text('Explore the demo'),
                        ),
                      ],
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: scheme.primary, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(text, style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ]),
          ),
        ],
      ),
    );
  }
}

class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: const Text('G',
          style: TextStyle(color: Color(0xFF4285F4), fontWeight: FontWeight.w800, fontSize: 14)),
    );
  }
}
