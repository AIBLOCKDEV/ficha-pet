import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/providers/auth_provider.dart';
import 'package:ficha_pet/screens/auth_screen.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/firestore_mapper.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';

class _FakeSocialApiService extends ApiService {
  final ApiResult<SocialAuthOutcome> Function()? onGoogle;
  final ApiResult<SocialAuthOutcome> Function()? onApple;
  final ApiResult<AuthPayload> Function({
    required String name,
    required String role,
    required String phone,
    required String clinicName,
  })? onComplete;
  int logoutCalls = 0;

  _FakeSocialApiService({
    super.sessionStorage,
    this.onGoogle,
    this.onApple,
    this.onComplete,
  });

  @override
  bool get isFirebaseBackend => true;

  @override
  bool get supportsPasswordReset => true;

  @override
  bool get supportsSocialAuth => true;

  @override
  Future<bool> checkServerHealth() async => true;

  @override
  Future<void> logoutRemote() async {
    logoutCalls++;
    await setToken(null);
  }

  @override
  Future<ApiResult<SocialAuthOutcome>> signInWithGoogleRemote() async {
    return onGoogle!();
  }

  @override
  Future<ApiResult<SocialAuthOutcome>> signInWithAppleRemote() async {
    return onApple!();
  }

  @override
  Future<ApiResult<AuthPayload>> completeSocialProfileRemote({
    required String name,
    required String role,
    String phone = '',
    String clinicName = '',
  }) async {
    return onComplete!(
      name: name,
      role: role,
      phone: phone,
      clinicName: clinicName,
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('FirestoreMapper generates 32-char secure nonce and 64-char sha256 hex', () {
    final n1 = FirestoreMapper.generateRawNonce();
    final n2 = FirestoreMapper.generateRawNonce();
    expect(n1.length, 32);
    expect(n2.length, 32);
    expect(n1 == n2, isFalse);

    final digest = FirestoreMapper.sha256Hex('ficha-pet-nonce');
    expect(digest.length, 64);
    expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(digest), isTrue);
  });

  test('AuthProvider authenticates existing Google user immediately without onboarding', () async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    const existingUser = AppUser(
      id: 'uid_google_1',
      name: 'Camila Rojas',
      email: 'camila@gmail.com',
      role: 'owner',
      createdAt: '2026-12-03T00:00:00Z',
    );
    final api = _FakeSocialApiService(
      sessionStorage: session,
      onGoogle: () => const ApiResult.ok(
        SocialAuthOutcome(
          authenticated: AuthPayload(token: 'uid_google_1', user: existingUser),
        ),
      ),
    );
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.initialize();

    final pending = await auth.signInWithGoogle();
    expect(pending, isNull);
    expect(auth.isAuthenticated, isTrue);
    expect(auth.currentUser?.id, 'uid_google_1');
    expect(auth.pendingSocialProfile, isNull);
  });

  test('AuthProvider handles first-time Apple sign-in onboarding and cancellation', () async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    String? recordedRole;
    String? recordedClinic;

    final api = _FakeSocialApiService(
      sessionStorage: session,
      onApple: () => const ApiResult.ok(
        SocialAuthOutcome(
          pendingProfile: SocialPendingProfile(
            uid: 'uid_apple_1',
            email: 'vet@icloud.com',
            displayName: 'Dr. Marcos',
            provider: 'apple',
          ),
        ),
      ),
      onComplete: ({
        required String name,
        required String role,
        required String phone,
        required String clinicName,
      }) {
        recordedRole = role;
        recordedClinic = clinicName;
        return ApiResult.ok(
          AuthPayload(
            token: 'uid_apple_1',
            user: AppUser(
              id: 'uid_apple_1',
              name: name,
              email: 'vet@icloud.com',
              role: role,
              clinicName: clinicName,
              phone: phone,
              createdAt: '2026-12-03T00:00:00Z',
            ),
          ),
        );
      },
    );

    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.initialize();

    final pending = await auth.signInWithApple();
    expect(pending?.provider, 'apple');
    expect(auth.isAuthenticated, isFalse);
    expect(auth.pendingSocialProfile?.uid, 'uid_apple_1');

    // Cancel clears pending and signs out
    await auth.cancelSocialRegistration();
    expect(auth.pendingSocialProfile, isNull);
    expect(api.logoutCalls, 1);

    // Re-attempt and complete as Veterinario
    await auth.signInWithApple();
    final created = await auth.completeSocialRegistration(
      name: 'Dr. Marcos Díaz',
      role: 'vet',
      clinicName: 'Clínica Sur',
    );
    expect(recordedRole, 'vet');
    expect(recordedClinic, 'Clínica Sur');
    expect(created.isVet, isTrue);
    expect(auth.isAuthenticated, isTrue);
    expect(auth.pendingSocialProfile, isNull);
  });

  test('Social login with hidden (empty) email keeps other cached users and skips offline verifier', () async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = _FakeSocialApiService(
      sessionStorage: session,
      onGoogle: () => const ApiResult.ok(
        SocialAuthOutcome(
          authenticated: AuthPayload(
            token: 'uid_a',
            user: AppUser(id: 'uid_a', name: 'Usuario A', email: '', createdAt: '2026-12-03T00:00:00Z'),
          ),
        ),
      ),
      onApple: () => const ApiResult.ok(
        SocialAuthOutcome(
          authenticated: AuthPayload(
            token: 'uid_b',
            user: AppUser(id: 'uid_b', name: 'Usuario B', email: '', createdAt: '2026-12-03T00:00:00Z'),
          ),
        ),
      ),
    );
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.initialize();

    await auth.signInWithGoogle();
    await auth.signInWithApple();

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('registered_users_v2') ?? '';
    expect(raw.contains('uid_a'), isTrue);
    expect(raw.contains('uid_b'), isTrue);
    expect(await session.verifyOfflinePassword('uid_b', ''), isFalse);
  });

  testWidgets('AuthScreen on Android renders Google button only (login & register tabs)', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = _FakeSocialApiService(sessionStorage: session);
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.initialize();

    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const MaterialApp(
          home: AuthScreen(
            showDevControls: false,
            platformOverride: TargetPlatform.android,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Continuar con Google'), findsOneWidget);
    expect(find.text('Continuar con Apple'), findsNothing);

    await tester.tap(find.text('Registrarse'));
    await tester.pumpAndSettle();

    expect(find.text('Continuar con Google'), findsOneWidget);
    expect(find.text('Continuar con Apple'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AuthScreen on iOS renders Apple + Google and completes first-time Vet onboarding', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = _FakeSocialApiService(
      sessionStorage: session,
      onApple: () => const ApiResult.ok(
        SocialAuthOutcome(
          pendingProfile: SocialPendingProfile(
            uid: 'uid_apple_ios',
            email: 'sofia@icloud.com',
            displayName: 'Sofía Castro',
            provider: 'apple',
          ),
        ),
      ),
      onComplete: ({
        required String name,
        required String role,
        required String phone,
        required String clinicName,
      }) =>
          ApiResult.ok(
        AuthPayload(
          token: 'uid_apple_ios',
          user: AppUser(
            id: 'uid_apple_ios',
            name: name,
            email: 'sofia@icloud.com',
            role: role,
            clinicName: clinicName,
            createdAt: '2026-12-03T00:00:00Z',
          ),
        ),
      ),
    );
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.initialize();

    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const MaterialApp(
          home: AuthScreen(
            showDevControls: false,
            platformOverride: TargetPlatform.iOS,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final appleBtn = find.text('Continuar con Apple');
    expect(appleBtn, findsOneWidget);
    expect(find.text('Continuar con Google'), findsOneWidget);

    await tester.ensureVisible(appleBtn);
    await tester.pumpAndSettle();
    await tester.tap(appleBtn);
    await tester.pumpAndSettle();

    // Onboarding modal asks Owner vs Vet
    expect(find.text('Completa tu perfil'), findsOneWidget);
    await tester.tap(find.text('Veterinario').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finalizar registro'));
    await tester.pumpAndSettle();

    expect(auth.isAuthenticated, isTrue);
    expect(auth.currentUser?.isVet, isTrue);
    expect(tester.takeException(), isNull);
  });
}
