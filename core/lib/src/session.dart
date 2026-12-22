import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';
import 'models.dart';

/// Where the login token is kept between runs.
abstract interface class TokenStore {
  Future<String?> read();
  Future<void> write(String? token);
}

class SecureTokenStore implements TokenStore {
  const SecureTokenStore();
  static const _storage = FlutterSecureStorage();
  static const _key = 'token';

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _key);
    } on Exception {
      // The phone's keys changed, e.g. after a restore. Logging in again fixes it.
      await _storage.delete(key: _key);
      return null;
    }
  }

  @override
  Future<void> write(String? token) =>
      token == null ? _storage.delete(key: _key) : _storage.write(key: _key, value: token);
}

/// Who is logged in.
class Session extends ChangeNotifier {
  Session(this.api, this._store) {
    api.onSignedOut = _forget;
    api.onBlocked = _stop;
  }

  final Api api;
  final TokenStore _store;

  Me? me;
  bool loading = true;

  /// Set when the saved login couldn't be checked, so the app can offer a retry.
  String? problem;

  /// Staff stopped this account. The login is kept, so it works again once they allow it.
  bool blocked = false;

  Future<void> restore() async {
    loading = true;
    problem = null;
    blocked = false;
    notifyListeners();
    api.token = await _store.read();
    if (api.token != null) {
      try {
        me = await api.me();
      } on ApiException catch (e) {
        if (api.token != null) problem = e.message;
      }
    }
    loading = false;
    notifyListeners();
  }

  Future<void> logIn(String phone, String code) async {
    final token = await api.verifyLogin(phone, code);
    api.token = token;
    me = await api.me();
    await _store.write(token);
    notifyListeners();
  }

  Future<void> rename(String name) async {
    me = await api.rename(name);
    notifyListeners();
  }

  Future<void> logOut() async {
    try {
      await api.logout();
    } on ApiException {
      // Offline: this phone still forgets the login.
    }
    _forget();
  }

  Future<void> deleteAccount() async {
    await api.deleteAccount();
    _forget();
  }

  void _stop() {
    if (blocked) return;
    blocked = true;
    me = null;
    notifyListeners();
  }

  void _forget() {
    api.token = null;
    me = null;
    problem = null;
    blocked = false;
    _store.write(null);
    notifyListeners();
  }
}

class SessionScope extends InheritedNotifier<Session> {
  const SessionScope({required Session session, required super.child, super.key}) : super(notifier: session);

  /// For building: rebuilds when the login changes.
  static Session watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionScope>()!.notifier!;

  /// For actions.
  static Session of(BuildContext context) => context.getInheritedWidgetOfExactType<SessionScope>()!.notifier!;
}

extension ApiOf on BuildContext {
  Api get api => SessionScope.of(this).api;
}

/// Small yes/no choices kept on this phone, like whether a carrier is working now.
abstract final class Prefs {
  static const _storage = FlutterSecureStorage();

  /// Null when it was never set, or can't be read.
  static Future<bool?> flag(String name) async {
    try {
      final value = await _storage.read(key: 'flag:$name');
      return value == null ? null : value == '1';
    } on Exception {
      return null;
    }
  }

  static Future<void> setFlag(String name, {required bool on}) async {
    try {
      await _storage.write(key: 'flag:$name', value: on ? '1' : '0');
    } on Exception {
      // Asked again next time; nothing breaks.
    }
  }
}
