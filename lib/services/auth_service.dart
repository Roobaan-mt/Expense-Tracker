import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import '../core/config.dart';

enum AuthStatus { initializing, signedOut, needsAuthorization, signedIn, demo }

class AppUser {
  const AppUser({required this.email, required this.name, this.photoUrl});
  final String email;
  final String name;
  final String? photoUrl;

  String get firstName => name.trim().split(' ').first;
  String get initials {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return email.isNotEmpty ? email[0].toUpperCase() : '?';
    return parts.take(2).map((p) => p[0].toUpperCase()).join();
  }
}

/// Google sign-in plus OAuth authorization for Drive and Sheets.
///
/// Only least-privilege scopes are requested:
///  * drive.file    – files this app created (the user's expense sheets)
///  * drive.appdata – a hidden per-user settings file (survives reinstalls)
///  * spreadsheets  – read/write sheets shared with the user by link
class AuthService extends ChangeNotifier {
  static const List<String> scopes = [
    'https://www.googleapis.com/auth/drive.file',
    'https://www.googleapis.com/auth/drive.appdata',
    'https://www.googleapis.com/auth/spreadsheets',
  ];

  AuthStatus _status = AuthStatus.initializing;
  AuthStatus get status => _status;

  GoogleSignInAccount? _account;
  AppUser? _user;
  AppUser? get user => _user;

  String? _accessToken;
  String? _error;
  String? get error => _error;

  bool _busy = false;
  bool get busy => _busy;

  StreamSubscription<GoogleSignInAuthenticationEvent>? _sub;

  GoogleSignIn get _signIn => GoogleSignIn.instance;

  Future<void> init() async {
    try {
      await _signIn.initialize(
        clientId: AppConfig.googleClientId.isEmpty ? null : AppConfig.googleClientId,
        serverClientId:
            AppConfig.googleServerClientId.isEmpty ? null : AppConfig.googleServerClientId,
      );
      _sub = _signIn.authenticationEvents.listen(_onAuthEvent, onError: (Object e) {
        _setError(e);
      });
      final account = await _signIn.attemptLightweightAuthentication();
      if (account == null && _status == AuthStatus.initializing) {
        _set(AuthStatus.signedOut);
      }
    } catch (e) {
      _error = _describe(e);
      _set(AuthStatus.signedOut);
    }
  }

  Future<void> _onAuthEvent(GoogleSignInAuthenticationEvent event) async {
    switch (event) {
      case GoogleSignInAuthenticationEventSignIn(:final user):
        _account = user;
        _user = AppUser(
          email: user.email,
          name: user.displayName ?? user.email.split('@').first,
          photoUrl: user.photoUrl,
        );
        // Silent authorization when scopes were granted before.
        final auth = await user.authorizationClient.authorizationForScopes(scopes);
        if (auth != null) {
          _accessToken = auth.accessToken;
          _set(AuthStatus.signedIn);
        } else {
          _set(AuthStatus.needsAuthorization);
        }
      case GoogleSignInAuthenticationEventSignOut():
        if (_status != AuthStatus.demo) _clear();
    }
  }

  /// User-initiated sign-in (button press).
  Future<void> signIn() async {
    _error = null;
    _busy = true;
    notifyListeners();
    try {
      if (!_signIn.supportsAuthenticate()) {
        throw BackendAuthUnsupported();
      }
      final account = await _signIn.authenticate(scopeHint: scopes);
      _account = account;
      await authorize();
    } catch (e) {
      _setError(e);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Requests Drive/Sheets access. Must be triggered by a user action.
  Future<void> authorize() async {
    final account = _account;
    if (account == null) return;
    _busy = true;
    notifyListeners();
    try {
      final auth = await account.authorizationClient.authorizeScopes(scopes);
      _accessToken = auth.accessToken;
      _user ??= AppUser(
        email: account.email,
        name: account.displayName ?? account.email.split('@').first,
        photoUrl: account.photoUrl,
      );
      _set(AuthStatus.signedIn);
    } catch (e) {
      _setError(e);
      _set(AuthStatus.needsAuthorization);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Starts the in-memory demo (no Google account needed).
  void startDemo() {
    _user = const AppUser(email: 'you@example.com', name: 'Demo User');
    _set(AuthStatus.demo);
  }

  /// Signs out of the app only. Spreadsheets and data stay in Google Drive.
  Future<void> signOut() async {
    if (_status != AuthStatus.demo) {
      try {
        await _signIn.signOut();
      } catch (_) {}
    }
    _clear();
  }

  /// Returns a valid access token, refreshing it silently if [forceRefresh].
  Future<String> accessToken({bool forceRefresh = false}) async {
    if (!forceRefresh && _accessToken != null) return _accessToken!;
    final account = _account;
    if (account == null) throw StateError('Not signed in');
    final auth = await account.authorizationClient.authorizationForScopes(scopes);
    if (auth == null) {
      _set(AuthStatus.needsAuthorization);
      throw StateError('Google access expired. Please grant access again.');
    }
    _accessToken = auth.accessToken;
    return _accessToken!;
  }

  http.Client createHttpClient() => _AuthClient(this);

  void _clear() {
    _account = null;
    _user = null;
    _accessToken = null;
    _set(AuthStatus.signedOut);
  }

  void _set(AuthStatus s) {
    _status = s;
    notifyListeners();
  }

  void _setError(Object e) {
    if (e is GoogleSignInException && e.code == GoogleSignInExceptionCode.canceled) {
      _error = AppConfig.isConfigured
          ? null
          : 'Sign-in was cancelled. If you did not cancel it, the Google OAuth '
              'client is probably not configured (see README).';
    } else {
      _error = _describe(e);
    }
    notifyListeners();
  }

  String _describe(Object e) {
    if (e is BackendAuthUnsupported) {
      return 'Google sign-in is not supported on this platform.';
    }
    if (e is GoogleSignInException) {
      if (e.code == GoogleSignInExceptionCode.clientConfigurationError) {
        final id = AppConfig.googleServerClientId;
        final loaded = id.isEmpty
            ? 'No client ID was loaded: run with --dart-define-from-file=config/google.json.'
            : 'Client ID loaded (…${id.substring(0, id.length < 12 ? id.length : 12)}). '
                'Check the Android OAuth client: package name and SHA-1 must match this build.';
        return 'Google sign-in configuration error. $loaded\n\n'
            'Details: ${e.description ?? 'none'}';
      }
      return e.description ?? e.code.name;
    }
    return e.toString();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

class BackendAuthUnsupported implements Exception {}

/// Adds the bearer token and transparently retries once on 401.
class _AuthClient extends http.BaseClient {
  _AuthClient(this._auth);
  final AuthService _auth;
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();

    http.Request copy(String token) {
      final r = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..followRedirects = request.followRedirects
        ..persistentConnection = request.persistentConnection
        ..bodyBytes = body;
      r.headers['Authorization'] = 'Bearer $token';
      return r;
    }

    var response = await _inner.send(copy(await _auth.accessToken()));
    if (response.statusCode == 401) {
      await response.stream.drain<void>();
      response = await _inner.send(copy(await _auth.accessToken(forceRefresh: true)));
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
