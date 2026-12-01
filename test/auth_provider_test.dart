import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ficha_pet/providers/auth_provider.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('register validates password >= 8, sends plaintext over API, surfaces 409 without fallback, and stores PBKDF2 verifier', () async {
    final secureStore = InMemorySecureKeyValueStore();
    final session = SecureSessionStorage(store: secureStore);
    String? sentPassword;
    var conflictMode = false;

    final client = MockClient((request) async {
      final body = json.decode(request.body) as Map<String, dynamic>;
      sentPassword = body['password']?.toString();
      if (conflictMode) {
        return http.Response(json.encode({'error': 'El correo ya está registrado'}), 409);
      }
      return http.Response(
        json.encode({
          'token': 'jwt_token_1',
          'user': {
            'id': 'usr_101',
            'name': body['name'],
            'email': body['email'],
            'phone': body['phone'] ?? '',
            'role': body['role'] ?? 'owner',
            'clinicName': body['clinicName'] ?? '',
            'createdAt': '2026-11-30T10:00:00.000Z',
          },
        }),
        201,
      );
    });

    final api = ApiService(client: client, sessionStorage: session);
    final auth = AuthProvider(apiService: api, sessionStorage: session);

    await expectLater(
      auth.register(name: 'Ana', email: 'ana@test.com', password: '123'),
      throwsA(isA<StateError>()),
    );

    final user = await auth.register(
      name: 'Ana',
      email: 'ana@test.com',
      password: 'Password123',
    );
    expect(user.id, 'usr_101');
    expect(sentPassword, 'Password123');
    expect(await session.readToken(), 'jwt_token_1');
    expect(await session.verifyOfflinePassword('usr_101', 'Password123'), isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('registered_passwords_v2'), isNull);

    conflictMode = true;
    await expectLater(
      auth.register(name: 'Ana 2', email: 'ana@test.com', password: 'Password123'),
      throwsA(isA<StateError>()),
    );
  });

  test('login handles offline PBKDF2 verification strictly and rejects 401 without offline fallback', () async {
    final secureStore = InMemorySecureKeyValueStore();
    final session = SecureSessionStorage(store: secureStore);
    var mode = 'ok';

    final client = MockClient((request) async {
      if (mode == 'offline') {
        throw const SocketException('Network unreachable');
      }
      if (mode == '401') {
        return http.Response(json.encode({'error': 'Credenciales inválidas'}), 401);
      }
      return http.Response(
        json.encode({
          'token': 'jwt_login_1',
          'user': {
            'id': 'usr_202',
            'name': 'Carlos',
            'email': 'carlos@test.com',
            'role': 'owner',
            'createdAt': '2026-11-30T10:00:00.000Z',
          },
        }),
        200,
      );
    });

    final api = ApiService(client: client, sessionStorage: session);
    final auth = AuthProvider(apiService: api, sessionStorage: session);

    // No verifier yet -> offline login fails (no bypass)
    mode = 'offline';
    await expectLater(
      auth.login(email: 'carlos@test.com', password: 'Password123'),
      throwsA(isA<StateError>()),
    );

    // Online login caches user + verifier
    mode = 'ok';
    await auth.login(email: 'carlos@test.com', password: 'Password123');
    await auth.logout();

    // 401 from server -> must NOT fall back to offline cache
    mode = '401';
    await expectLater(
      auth.login(email: 'carlos@test.com', password: 'Password123'),
      throwsA(isA<StateError>()),
    );

    // Network unreachable -> offline PBKDF2 verifies
    mode = 'offline';
    await expectLater(
      auth.login(email: 'carlos@test.com', password: 'WrongPassword'),
      throwsA(isA<StateError>()),
    );
    final offlineUser = await auth.login(
      email: 'carlos@test.com',
      password: 'Password123',
    );
    expect(offlineUser.id, 'usr_202');
  });

  test('Review Focus #2 (part 1): updateProfile syncs, needsReauth is non-destructive, deleteAccount requires server confirmation', () async {
    final secureStore = InMemorySecureKeyValueStore();
    final session = SecureSessionStorage(store: secureStore);
    var failServer = false;
    var deletedCallbackUser = '';

    final client = MockClient((request) async {
      if (failServer) {
        throw const SocketException('Offline');
      }
      if (request.method == 'POST' && request.url.path.endsWith('/auth/login')) {
        return http.Response(
          json.encode({
            'token': 'jwt_refreshed',
            'user': {
              'id': 'usr_303',
              'name': 'Sofía',
              'email': 'sofia@test.com',
              'role': 'owner',
              'createdAt': '2026-11-30T10:00:00.000Z',
            },
          }),
          200,
        );
      }
      if (request.method == 'PUT' && request.url.path.endsWith('/users/me')) {
        final body = json.decode(request.body) as Map<String, dynamic>;
        return http.Response(
          json.encode({
            'user': {
              'id': 'usr_303',
              'name': body['name'],
              'email': 'sofia@test.com',
              'role': 'owner',
              'advanceDays': body['advanceDays'] ?? 14,
              'createdAt': '2026-11-30T10:00:00.000Z',
            },
          }),
          200,
        );
      }
      if (request.method == 'DELETE' && request.url.path.endsWith('/users/me')) {
        return http.Response(json.encode({'deleted': true}), 200);
      }
      return http.Response('{}', 404);
    });

    final api = ApiService(client: client, sessionStorage: session);
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    auth.setOnAccountDeleted((uid) async {
      deletedCallbackUser = uid;
    });

    await auth.login(email: 'sofia@test.com', password: 'Password123');
    await auth.updateProfile(name: 'Sofía Nueva', advanceDays: 30);
    expect(auth.currentUser!.name, 'Sofía Nueva');
    expect(auth.currentUser!.advanceDays, 30);

    // Non-destructive re-auth state
    auth.markNeedsReauth();
    expect(auth.needsReauth, isTrue);
    expect(auth.isAuthenticated, isTrue);
    expect(auth.currentUser!.id, 'usr_303');

    await auth.reauthenticate('Password123');
    expect(auth.needsReauth, isFalse);
    expect(await session.readToken(), 'jwt_refreshed');

    // deleteAccount fails when offline without deleting local account
    failServer = true;
    await expectLater(auth.deleteAccount(), throwsA(isA<StateError>()));
    expect(auth.isAuthenticated, isTrue);

    // deleteAccount succeeds when online and clears credentials + runs callback
    failServer = false;
    await auth.deleteAccount();
    expect(auth.isAuthenticated, isFalse);
    expect(deletedCallbackUser, 'usr_303');
    expect(await session.readToken(), isNull);
    expect(await session.verifyOfflinePassword('usr_303', 'Password123'), isFalse);
  });

  test('loginDemo and loginDemoVet fall back cleanly to offline DEV demo session when server is unreachable', () async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final offlineClient = MockClient((_) async {
      throw const SocketException('Network unreachable');
    });
    final api = ApiService(client: offlineClient, sessionStorage: session);
    final auth = AuthProvider(apiService: api, sessionStorage: session);

    final owner = await auth.loginDemo();
    expect(auth.isAuthenticated, isTrue);
    expect(auth.isServerConnected, isFalse);
    expect(owner.role, 'owner');
    expect(owner.email, 'demo@fichapet.app');

    await auth.logout();

    final vet = await auth.loginDemoVet();
    expect(auth.isAuthenticated, isTrue);
    expect(auth.isServerConnected, isFalse);
    expect(vet.role, 'vet');
    expect(vet.email, 'vet@fichapet.app');
  });
}
