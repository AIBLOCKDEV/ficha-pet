import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';
import 'package:ficha_pet/utils/app_config.dart';

class AuthProvider with ChangeNotifier {
  static const String _usersKey = 'registered_users_v2';
  static const String _legacyPasswordsKey = 'registered_passwords_v2';
  static const String _legacyActiveUserIdKey = 'active_user_id_v2';

  final ApiService _apiService;
  final SecureSessionStorage _sessionStorage;

  AppUser? _currentUser;
  SocialPendingProfile? _pendingSocialProfile;
  bool _isInitialized = false;
  bool _isBusy = false;
  bool _isServerConnected = false;
  bool _needsReauth = false;
  Future<void> Function(String userId)? _onAccountDeleted;

  factory AuthProvider({
    ApiService? apiService,
    SecureSessionStorage? sessionStorage,
  }) {
    final resolvedSession = sessionStorage ?? SecureSessionStorage();
    final resolvedApi =
        apiService ?? ApiService(sessionStorage: resolvedSession);
    return AuthProvider._internal(
      apiService: resolvedApi,
      sessionStorage: resolvedSession,
    );
  }

  AuthProvider._internal({
    required ApiService apiService,
    required SecureSessionStorage sessionStorage,
  })  : _apiService = apiService,
        _sessionStorage = sessionStorage;

  AppUser? get currentUser => _currentUser;
  SocialPendingProfile? get pendingSocialProfile => _pendingSocialProfile;
  ApiService get apiService => _apiService;
  bool get isAuthenticated => _currentUser != null;
  bool get isInitialized => _isInitialized;
  bool get isBusy => _isBusy;
  bool get isServerConnected => _isServerConnected;
  bool get needsReauth => _needsReauth;
  bool get isFirebaseBackend => _apiService.isFirebaseBackend;
  bool get supportsSocialAuth => _apiService.supportsSocialAuth;

  void setOnAccountDeleted(Future<void> Function(String userId)? callback) {
    _onAccountDeleted = callback;
  }

  void markNeedsReauth() {
    if (_needsReauth) return;
    _needsReauth = true;
    notifyListeners();
  }

  ThemeMode get themeMode {
    switch (_currentUser?.themeMode) {
      case 'dark':
        return ThemeMode.dark;
      case 'system':
        return ThemeMode.system;
      default:
        return ThemeMode.light;
    }
  }

  int get themeSeedIndex => _currentUser?.themeSeedIndex ?? 0;

  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Limpia claves inseguras heredadas de v2.0 si existieran
      await prefs.remove(_legacyPasswordsKey);
      await prefs.remove(_legacyActiveUserIdKey);

      final activeId = await _sessionStorage.readActiveUserId();
      final token = await _sessionStorage.readToken();
      final users = await _loadAllUsers(prefs);

      if (_apiService.isFirebaseBackend) {
        final remoteRes = await _apiService.restoreSessionUserRemote();
        if (remoteRes.isOk && remoteRes.data != null) {
          final remoteUser = remoteRes.data!;
          users.removeWhere((u) => u.id == remoteUser.id);
          users.add(remoteUser);
          await _saveAllUsers(prefs, users);
          await _sessionStorage.saveActiveUserId(remoteUser.id);
          _currentUser = remoteUser;
          _isServerConnected = true;
          _isInitialized = true;
          notifyListeners();
          return;
        } else if (remoteRes.error == ApiErrorKind.forbidden ||
            remoteRes.error == ApiErrorKind.accountSuspended) {
          await _sessionStorage.saveActiveUserId(null);
          await _sessionStorage.saveToken(null);
          _currentUser = null;
          _isServerConnected = true;
          _isInitialized = true;
          notifyListeners();
          return;
        }
      }

      if (activeId != null &&
          activeId.isNotEmpty &&
          token != null &&
          token.isNotEmpty) {
        for (final u in users) {
          if (u.id == activeId) {
            _currentUser = u;
            break;
          }
        }
      }
      _isServerConnected = await _apiService.checkServerHealth();
    } catch (e) {
      debugPrint('Error initializing auth: $e');
    } finally {
      _isInitialized = true;
      notifyListeners();
    }
  }

  Future<List<AppUser>> _loadAllUsers(SharedPreferences prefs) async {
    final raw = prefs.getString(_usersKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = json.decode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(AppUser.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveAllUsers(
    SharedPreferences prefs,
    List<AppUser> users,
  ) async {
    final encoded = json.encode(users.map((u) => u.toJson()).toList());
    await prefs.setString(_usersKey, encoded);
  }

  Future<AppUser> register({
    required String name,
    required String email,
    required String password,
    String phone = '',
    String role = 'owner',
    String clinicName = '',
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanName = name.trim();
    if (cleanName.length < 2) {
      throw StateError('Ingresa tu nombre completo');
    }
    if (!cleanEmail.contains('@') || !cleanEmail.contains('.')) {
      throw StateError('Ingresa un correo válido');
    }
    if (password.length < 8) {
      throw StateError('La contraseña debe tener al menos 8 caracteres');
    }

    _isBusy = true;
    notifyListeners();
    try {
      final res = await _apiService.registerRemote(
        name: cleanName,
        email: cleanEmail,
        password: password,
        phone: phone.trim(),
        role: role == 'vet' ? 'vet' : 'owner',
        clinicName: role == 'vet' ? clinicName.trim() : '',
      );

      if (!res.isOk || res.data == null) {
        if (res.isNetworkError) {
          _isServerConnected = false;
          throw StateError(
            'Conéctate al servidor para crear una cuenta nueva.',
          );
        }
        throw StateError(res.message ?? 'No se pudo registrar la cuenta');
      }

      final user = res.data!.user;
      _isServerConnected = true;
      _needsReauth = false;

      final prefs = await SharedPreferences.getInstance();
      final users = await _loadAllUsers(prefs);
      users.removeWhere((u) => u.id == user.id || u.email.toLowerCase() == cleanEmail);
      users.add(user);
      await _saveAllUsers(prefs, users);

      await _sessionStorage.saveActiveUserId(user.id);
      await _sessionStorage.saveOfflineVerifier(user.id, password);
      _currentUser = user;
      return user;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<AppUser> login({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (password.isEmpty) {
      throw StateError('Ingresa tu contraseña');
    }

    _isBusy = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final users = await _loadAllUsers(prefs);

      final res = await _apiService.loginRemote(
        email: cleanEmail,
        password: password,
      );

      if (res.isOk && res.data != null) {
        final remoteUser = res.data!.user;
        _isServerConnected = true;
        _needsReauth = false;

        final existingIdx = users.indexWhere((u) => u.id == remoteUser.id);
        if (existingIdx == -1) {
          users.add(remoteUser);
        } else {
          users[existingIdx] = remoteUser;
        }
        await _saveAllUsers(prefs, users);
        await _sessionStorage.saveActiveUserId(remoteUser.id);
        await _sessionStorage.saveOfflineVerifier(remoteUser.id, password);
        _currentUser = remoteUser;
        return remoteUser;
      }

      if (!res.isNetworkError) {
        throw StateError(res.message ?? 'Credenciales inválidas');
      }

      _isServerConnected = false;
      AppUser? found;
      for (final u in users) {
        if (u.email.toLowerCase() == cleanEmail) {
          found = u;
          break;
        }
      }
      if (found == null) {
        throw StateError(
          'Sin conexión al servidor y sin sesión previa en este dispositivo',
        );
      }

      final verified =
          await _sessionStorage.verifyOfflinePassword(found.id, password);
      if (!verified) {
        throw StateError('Contraseña incorrecta');
      }

      await _sessionStorage.saveActiveUserId(found.id);
      _currentUser = found;
      return found;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<AppUser> reauthenticate(String password) async {
    final user = _currentUser;
    if (user == null) {
      throw StateError('No hay sesión activa');
    }
    final res = await _apiService.loginRemote(
      email: user.email,
      password: password,
    );
    if (!res.isOk || res.data == null) {
      throw StateError(res.message ?? 'No se pudo validar tu contraseña');
    }
    _needsReauth = false;
    _isServerConnected = true;
    _currentUser = res.data!.user;
    await _sessionStorage.saveActiveUserId(res.data!.user.id);
    await _sessionStorage.saveOfflineVerifier(res.data!.user.id, password);
    notifyListeners();
    return res.data!.user;
  }

  Future<String> currentServerUrl() => _apiService.getBaseUrl();

  Future<void> setServerUrl(String url) => _apiService.setBaseUrl(url);

  Future<bool> testServerConnection() async {
    final ok = await _apiService.checkServerHealth();
    _isServerConnected = ok;
    notifyListeners();
    return ok;
  }

  Future<AppUser> loginDemo() async {
    return _loginOrRegisterDevDemo(
      offlineId: 'usr_demo_local_owner',
      name: 'Usuario Demo',
      email: 'demo@fichapet.app',
      password: 'Demo12345',
      phone: '+56 9 5551 2345',
      role: 'owner',
    );
  }

  Future<AppUser> loginDemoVet() async {
    return _loginOrRegisterDevDemo(
      offlineId: 'usr_demo_local_vet',
      name: 'Dra. Sofía Vet',
      email: 'vet@fichapet.app',
      password: 'Vet123456',
      phone: '+56 9 8880 1122',
      role: 'vet',
      clinicName: 'Clínica Veterinaria Ficha Pet',
    );
  }

  Future<AppUser> _loginOrRegisterDevDemo({
    required String offlineId,
    required String name,
    required String email,
    required String password,
    required String phone,
    required String role,
    String clinicName = '',
  }) async {
    if (!AppConfig.devMode) {
      throw StateError('Acceso demo deshabilitado en producción');
    }

    _isBusy = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final users = await _loadAllUsers(prefs);

      final loginRes = await _apiService.loginRemote(
        email: email,
        password: password,
      );
      if (loginRes.isOk && loginRes.data != null) {
        return await _persistAuthenticatedUser(
          prefs,
          users,
          loginRes.data!.user,
          password,
        );
      }

      if (!loginRes.isNetworkError) {
        final regRes = await _apiService.registerRemote(
          name: name,
          email: email,
          password: password,
          phone: phone,
          role: role,
          clinicName: clinicName,
        );
        if (regRes.isOk && regRes.data != null) {
          return await _persistAuthenticatedUser(
            prefs,
            users,
            regRes.data!.user,
            password,
          );
        }
      }

      // En DEV_MODE permitimos probar el flujo demo aunque el servidor local
      // aún no sea alcanzable desde el teléfono.
      _isServerConnected = false;
      _needsReauth = false;
      AppUser? cached;
      for (final u in users) {
        if (u.email.toLowerCase() == email) {
          cached = u;
          break;
        }
      }
      final demoUser = cached ??
          AppUser(
            id: offlineId,
            name: name,
            email: email,
            phone: phone,
            role: role,
            clinicName: clinicName,
            createdAt: DateTime.now().toIso8601String(),
          );
      if (cached == null) {
        users.add(demoUser);
        await _saveAllUsers(prefs, users);
      }
      await _sessionStorage.saveActiveUserId(demoUser.id);
      _currentUser = demoUser;
      return demoUser;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<AppUser> _persistAuthenticatedUser(
    SharedPreferences prefs,
    List<AppUser> users,
    AppUser user,
    String password,
  ) async {
    _isServerConnected = true;
    _needsReauth = false;
    users.removeWhere(
      (u) =>
          u.id == user.id ||
          (user.email.isNotEmpty &&
              u.email.toLowerCase() == user.email.toLowerCase()),
    );
    users.add(user);
    await _saveAllUsers(prefs, users);
    await _sessionStorage.saveActiveUserId(user.id);
    if (password.isNotEmpty) {
      await _sessionStorage.saveOfflineVerifier(user.id, password);
    }
    _currentUser = user;
    return user;
  }

  Future<void> updateProfile({
    String? name,
    String? phone,
    String? clinicName,
    String? avatarBase64,
    int? themeSeedIndex,
    String? themeMode,
    bool? pushEnabled,
    int? advanceDays,
  }) async {
    final user = _currentUser;
    if (user == null) return;

    final updated = user.copyWith(
      name: name ?? user.name,
      phone: phone ?? user.phone,
      clinicName: clinicName ?? user.clinicName,
      avatarBase64: avatarBase64 ?? user.avatarBase64,
      themeSeedIndex: themeSeedIndex ?? user.themeSeedIndex,
      themeMode: themeMode ?? user.themeMode,
      pushEnabled: pushEnabled ?? user.pushEnabled,
      advanceDays: advanceDays ?? user.advanceDays,
    );

    final prefs = await SharedPreferences.getInstance();
    final users = await _loadAllUsers(prefs);
    final idx = users.indexWhere((u) => u.id == user.id);
    if (idx != -1) {
      users[idx] = updated;
    } else {
      users.add(updated);
    }
    await _saveAllUsers(prefs, users);
    _currentUser = updated;
    notifyListeners();

    final remoteRes = await _apiService.updateProfileRemote(updated);
    if (remoteRes.isOk && remoteRes.data != null) {
      _isServerConnected = true;
      _currentUser = remoteRes.data!;
      final refreshed = await _loadAllUsers(prefs);
      final rIdx = refreshed.indexWhere((u) => u.id == user.id);
      if (rIdx != -1) {
        refreshed[rIdx] = remoteRes.data!;
        await _saveAllUsers(prefs, refreshed);
      }
      notifyListeners();
    } else if (remoteRes.error == ApiErrorKind.unauthorized) {
      markNeedsReauth();
    }
  }

  Future<void> deleteAccount() async {
    final user = _currentUser;
    if (user == null) {
      throw StateError('No hay cuenta activa');
    }

    _isBusy = true;
    notifyListeners();
    try {
      final res = await _apiService.deleteAccountRemote();
      if (!res.isOk) {
        if (res.error == ApiErrorKind.unauthorized) {
          markNeedsReauth();
          throw StateError(
            'Tu sesión expiró. Vuelve a iniciar sesión para eliminar tu cuenta del servidor.',
          );
        }
        throw StateError(
          res.message ??
              'Necesitas conexión al servidor para eliminar tu cuenta por completo.',
        );
      }

      if (_onAccountDeleted != null) {
        await _onAccountDeleted!(user.id);
      }

      final prefs = await SharedPreferences.getInstance();
      final users = await _loadAllUsers(prefs);
      users.removeWhere((u) => u.id == user.id);
      await _saveAllUsers(prefs, users);
      await _sessionStorage.clearUserCredentials(user.id);

      _currentUser = null;
      _needsReauth = false;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> sendPasswordReset(String email) async {
    final res = await _apiService.sendPasswordResetEmailRemote(email);
    if (!res.isOk) {
      throw StateError(res.message ?? 'No se pudo enviar el correo de recuperación');
    }
  }

  Future<SocialPendingProfile?> signInWithGoogle() =>
      _runSocialSignIn(_apiService.signInWithGoogleRemote);

  Future<SocialPendingProfile?> signInWithApple() =>
      _runSocialSignIn(_apiService.signInWithAppleRemote);

  Future<SocialPendingProfile?> _runSocialSignIn(
    Future<ApiResult<SocialAuthOutcome>> Function() remoteCall,
  ) async {
    _isBusy = true;
    notifyListeners();
    try {
      final res = await remoteCall();
      if (!res.isOk || res.data == null) {
        throw StateError(res.message ?? 'No se pudo iniciar sesión');
      }
      final outcome = res.data!;
      if (outcome.authenticated != null) {
        final prefs = await SharedPreferences.getInstance();
        final users = await _loadAllUsers(prefs);
        await _persistAuthenticatedUser(
          prefs,
          users,
          outcome.authenticated!.user,
          '',
        );
        _pendingSocialProfile = null;
        return null;
      }
      _pendingSocialProfile = outcome.pendingProfile;
      return _pendingSocialProfile;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<AppUser> completeSocialRegistration({
    required String name,
    required String role,
    String phone = '',
    String clinicName = '',
  }) async {
    final cleanName = name.trim();
    if (cleanName.length < 2) {
      throw StateError('Ingresa tu nombre completo');
    }
    _isBusy = true;
    notifyListeners();
    try {
      final res = await _apiService.completeSocialProfileRemote(
        name: cleanName,
        role: role == 'vet' ? 'vet' : 'owner',
        phone: phone.trim(),
        clinicName: role == 'vet' ? clinicName.trim() : '',
      );
      if (!res.isOk || res.data == null) {
        throw StateError(res.message ?? 'No se pudo completar el registro');
      }
      final prefs = await SharedPreferences.getInstance();
      final users = await _loadAllUsers(prefs);
      await _persistAuthenticatedUser(prefs, users, res.data!.user, '');
      _pendingSocialProfile = null;
      return res.data!.user;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> cancelSocialRegistration() async {
    _pendingSocialProfile = null;
    try {
      await _apiService.logoutRemote();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> logout() async {
    _pendingSocialProfile = null;
    try {
      await _apiService.logoutRemote();
    } catch (_) {}
    await _sessionStorage.saveActiveUserId(null);
    await _sessionStorage.saveToken(null);
    _currentUser = null;
    _needsReauth = false;
    notifyListeners();
  }
}
