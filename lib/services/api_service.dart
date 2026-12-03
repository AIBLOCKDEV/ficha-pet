import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/models/support_ticket.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';
import 'package:ficha_pet/utils/app_config.dart';

enum ApiErrorKind {
  none,
  networkUnavailable,
  unauthorized,
  forbidden,
  accountSuspended,
  notFound,
  conflict,
  validationError,
  rateLimited,
  serverError,
}

class ApiResult<T> {
  final T? data;
  final ApiErrorKind error;
  final String? message;

  const ApiResult._({
    this.data,
    required this.error,
    this.message,
  });

  const ApiResult.ok(T data)
      : this._(data: data, error: ApiErrorKind.none);

  const ApiResult.fail(ApiErrorKind error, [String? message])
      : this._(error: error, message: message);

  bool get isOk => error == ApiErrorKind.none;
  bool get isNetworkError => error == ApiErrorKind.networkUnavailable;
}

class AuthPayload {
  final String token;
  final AppUser user;

  const AuthPayload({required this.token, required this.user});
}

class SocialPendingProfile {
  final String uid;
  final String email;
  final String displayName;
  final String provider; // 'google' | 'apple'

  const SocialPendingProfile({
    required this.uid,
    required this.email,
    required this.displayName,
    required this.provider,
  });
}

class SocialAuthOutcome {
  final AuthPayload? authenticated;
  final SocialPendingProfile? pendingProfile;

  const SocialAuthOutcome({
    this.authenticated,
    this.pendingProfile,
  });

  bool get needsOnboarding =>
      authenticated == null && pendingProfile != null;
}

class DeltaSyncPayload {
  final List<Pet> pets;
  final List<int> deletedIds;
  final List<int>? activePetIds;
  final List<PetMessage> messages;
  final String serverTime;

  const DeltaSyncPayload({
    required this.pets,
    required this.deletedIds,
    this.activePetIds,
    this.messages = const [],
    required this.serverTime,
  });
}

class ApiService {
  static const String _serverUrlKey = 'api_server_url_v2';

  final http.Client _client;
  final SecureSessionStorage _sessionStorage;

  ApiService({
    http.Client? client,
    SecureSessionStorage? sessionStorage,
  })  : _client = client ?? http.Client(),
        _sessionStorage = sessionStorage ?? SecureSessionStorage();

  bool get isFirebaseBackend => false;
  bool get supportsPasswordReset => false;
  bool get supportsSocialAuth => false;

  Future<void> logoutRemote() async {}

  Future<ApiResult<bool>> sendPasswordResetEmailRemote(String email) async {
    return const ApiResult.fail(
      ApiErrorKind.validationError,
      'Restablecimiento por correo solo disponible en Firebase',
    );
  }

  Future<ApiResult<AppUser?>> restoreSessionUserRemote() async {
    return const ApiResult.ok(null);
  }

  Future<ApiResult<SocialAuthOutcome>> signInWithGoogleRemote() async {
    return const ApiResult.fail(
      ApiErrorKind.validationError,
      'Inicio con Google solo disponible en Firebase',
    );
  }

  Future<ApiResult<SocialAuthOutcome>> signInWithAppleRemote() async {
    return const ApiResult.fail(
      ApiErrorKind.validationError,
      'Inicio con Apple solo disponible en Firebase',
    );
  }

  Future<ApiResult<AuthPayload>> completeSocialProfileRemote({
    required String name,
    required String role,
    String phone = '',
    String clinicName = '',
  }) async {
    return const ApiResult.fail(
      ApiErrorKind.validationError,
      'Registro social solo disponible en Firebase',
    );
  }

  Future<String> getBaseUrl() async {
    if (!AppConfig.devMode) {
      return AppConfig.defaultApiBaseUrl;
    }
    final prefs = await SharedPreferences.getInstance();
    final custom = prefs.getString(_serverUrlKey);
    if (custom != null && AppConfig.isValidServerUrl(custom)) {
      return custom.trim().replaceAll(RegExp(r'/+$'), '');
    }
    return AppConfig.defaultApiBaseUrl;
  }

  Future<void> setBaseUrl(String url) async {
    if (!AppConfig.devMode) {
      throw StateError('No es posible cambiar la URL del servidor en producción');
    }
    final clean = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (!AppConfig.isValidServerUrl(clean)) {
      throw StateError('URL de servidor inválida');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_serverUrlKey, clean);
  }

  Future<String?> getToken() => _sessionStorage.readToken();

  Future<void> setToken(String? token) => _sessionStorage.saveToken(token);

  Future<Map<String, String>> _headers({bool authenticated = true}) async {
    final token = authenticated ? await getToken() : null;
    return {
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  ApiErrorKind _mapStatus(int statusCode) {
    switch (statusCode) {
      case 401:
        return ApiErrorKind.unauthorized;
      case 403:
        return ApiErrorKind.forbidden;
      case 404:
        return ApiErrorKind.notFound;
      case 409:
        return ApiErrorKind.conflict;
      case 429:
        return ApiErrorKind.rateLimited;
      case 400:
      case 413:
      case 422:
        return ApiErrorKind.validationError;
      default:
        return ApiErrorKind.serverError;
    }
  }

  String? _extractErrorMessage(String rawBody) {
    try {
      final decoded = json.decode(rawBody);
      if (decoded is Map<String, dynamic>) {
        return decoded['error']?.toString();
      }
    } catch (_) {}
    return null;
  }

  Future<ApiResult<T>> _execute<T>(
    Future<http.Response> Function() requestFn,
    T Function(dynamic body) parser,
  ) async {
    try {
      final res = await requestFn().timeout(const Duration(seconds: 6));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = res.body.trim().isEmpty ? <String, dynamic>{} : json.decode(res.body);
        return ApiResult.ok(parser(decoded));
      }
      final errMsg = _extractErrorMessage(res.body);
      var kind = _mapStatus(res.statusCode);
      if (kind == ApiErrorKind.forbidden &&
          errMsg != null &&
          errMsg.toLowerCase().contains('suspendid')) {
        kind = ApiErrorKind.accountSuspended;
      }
      return ApiResult.fail(
        kind,
        errMsg ?? 'Error del servidor (${res.statusCode})',
      );
    } on SocketException catch (e) {
      debugPrint('Network unavailable: $e');
      return const ApiResult.fail(
        ApiErrorKind.networkUnavailable,
        'Sin conexión con el servidor',
      );
    } on TimeoutException catch (e) {
      debugPrint('Request timeout: $e');
      return const ApiResult.fail(
        ApiErrorKind.networkUnavailable,
        'Tiempo de espera agotado al conectar con el servidor',
      );
    } on http.ClientException catch (e) {
      debugPrint('HTTP client error: $e');
      return const ApiResult.fail(
        ApiErrorKind.networkUnavailable,
        'No se pudo contactar al servidor',
      );
    } catch (e) {
      debugPrint('Unexpected API error: $e');
      return const ApiResult.fail(
        ApiErrorKind.serverError,
        'Respuesta inesperada del servidor',
      );
    }
  }

  Future<bool> checkServerHealth() async {
    final base = await getBaseUrl();
    final res = await _execute<bool>(
      () => _client.get(Uri.parse('$base/health')),
      (body) => body is Map<String, dynamic> && body['status'] == 'ok',
    );
    return res.isOk && (res.data == true);
  }

  Future<ApiResult<AuthPayload>> registerRemote({
    required String name,
    required String email,
    required String password,
    String phone = '',
    String role = 'owner',
    String clinicName = '',
  }) async {
    final base = await getBaseUrl();
    final result = await _execute<AuthPayload>(
      () async => _client.post(
        Uri.parse('$base/auth/register'),
        headers: await _headers(authenticated: false),
        body: json.encode({
          'name': name,
          'email': email,
          'password': password,
          'phone': phone,
          'role': role,
          'clinicName': clinicName,
        }),
      ),
      (body) {
        final map = body as Map<String, dynamic>;
        return AuthPayload(
          token: map['token']?.toString() ?? '',
          user: AppUser.fromJson(map['user'] as Map<String, dynamic>),
        );
      },
    );
    if (result.isOk && result.data != null && result.data!.token.isNotEmpty) {
      await setToken(result.data!.token);
    }
    return result;
  }

  Future<ApiResult<AuthPayload>> loginRemote({
    required String email,
    required String password,
  }) async {
    final base = await getBaseUrl();
    final result = await _execute<AuthPayload>(
      () async => _client.post(
        Uri.parse('$base/auth/login'),
        headers: await _headers(authenticated: false),
        body: json.encode({
          'email': email,
          'password': password,
        }),
      ),
      (body) {
        final map = body as Map<String, dynamic>;
        return AuthPayload(
          token: map['token']?.toString() ?? '',
          user: AppUser.fromJson(map['user'] as Map<String, dynamic>),
        );
      },
    );
    if (result.isOk && result.data != null && result.data!.token.isNotEmpty) {
      await setToken(result.data!.token);
    }
    return result;
  }

  Future<ApiResult<AppUser>> updateProfileRemote(AppUser user) async {
    final base = await getBaseUrl();
    return _execute<AppUser>(
      () async => _client.put(
        Uri.parse('$base/users/me'),
        headers: await _headers(),
        body: json.encode({
          'name': user.name,
          'phone': user.phone,
          'clinicName': user.clinicName,
          'avatarBase64': user.avatarBase64,
          'themeSeedIndex': user.themeSeedIndex,
          'themeMode': user.themeMode,
          'pushEnabled': user.pushEnabled,
          'advanceDays': user.advanceDays,
        }),
      ),
      (body) => AppUser.fromJson((body as Map<String, dynamic>)['user'] as Map<String, dynamic>),
    );
  }

  Future<ApiResult<bool>> deleteAccountRemote() async {
    final base = await getBaseUrl();
    return _execute<bool>(
      () async => _client.delete(
        Uri.parse('$base/users/me'),
        headers: await _headers(),
      ),
      (body) => (body as Map<String, dynamic>)['deleted'] == true,
    );
  }

  Future<ApiResult<List<Pet>>> fetchPetsRemote() async {
    final base = await getBaseUrl();
    return _execute<List<Pet>>(
      () async => _client.get(
        Uri.parse('$base/pets'),
        headers: await _headers(),
      ),
      (body) {
        final list = body is Map<String, dynamic>
            ? (body['pets'] as List<dynamic>? ?? [])
            : (body as List<dynamic>);
        return list.whereType<Map<String, dynamic>>().map(Pet.fromJson).toList();
      },
    );
  }

  Future<ApiResult<DeltaSyncPayload>> syncDeltaRemote({
    required List<int> deletedIds,
    String? since,
  }) async {
    final base = await getBaseUrl();
    return _execute<DeltaSyncPayload>(
      () async => _client.post(
        Uri.parse('$base/pets/sync'),
        headers: await _headers(),
        body: json.encode({
          'deletedIds': deletedIds,
          if (since != null && since.isNotEmpty) 'since': since,
        }),
      ),
      (body) {
        final map = body as Map<String, dynamic>;
        final petsList = (map['pets'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(Pet.fromJson)
            .toList();
        final deleted = (map['deletedIds'] as List<dynamic>? ?? [])
            .map((e) => (e as num).toInt())
            .toList();
        final activeRaw = map['activePetIds'];
        final activeIds = activeRaw is List<dynamic>
            ? activeRaw.map((e) => (e as num).toInt()).toList()
            : null;
        final messagesList = (map['messages'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(PetMessage.fromJson)
            .toList();
        return DeltaSyncPayload(
          pets: petsList,
          deletedIds: deleted,
          activePetIds: activeIds,
          messages: messagesList,
          serverTime: map['serverTime']?.toString() ?? '',
        );
      },
    );
  }

  Future<ApiResult<Pet>> upsertPetRemote(Pet pet) async {
    final id = pet.id;
    if (id == null) {
      return const ApiResult.fail(ApiErrorKind.validationError, 'pet.id requerido');
    }
    final base = await getBaseUrl();
    return _execute<Pet>(
      () async => _client.put(
        Uri.parse('$base/pets/$id'),
        headers: await _headers(),
        body: json.encode({'pet': pet.toJson(includeLocalPaths: false)}),
      ),
      (body) => Pet.fromJson((body as Map<String, dynamic>)['pet'] as Map<String, dynamic>),
    );
  }

  Future<ApiResult<bool>> deletePetRemote(int petId) async {
    final base = await getBaseUrl();
    return _execute<bool>(
      () async => _client.delete(
        Uri.parse('$base/pets/$petId'),
        headers: await _headers(),
      ),
      (_) => true,
    );
  }

  Future<ApiResult<Pet>> linkPetForVetRemote({
    required String shareCode,
    int? petId,
  }) async {
    final base = await getBaseUrl();
    return _execute<Pet>(
      () async => _client.post(
        Uri.parse('$base/vet/link'),
        headers: await _headers(),
        body: json.encode({
          'shareCode': shareCode,
          if (petId != null) 'petId': petId,
        }),
      ),
      (body) => Pet.fromJson((body as Map<String, dynamic>)['pet'] as Map<String, dynamic>),
    );
  }

  Future<ApiResult<bool>> revokeVetRemote({
    required int petId,
    required String vetId,
  }) async {
    final base = await getBaseUrl();
    return _execute<bool>(
      () async => _client.delete(
        Uri.parse('$base/pets/$petId/vets/${Uri.encodeComponent(vetId)}'),
        headers: await _headers(),
      ),
      (_) => true,
    );
  }

  Future<ApiResult<Pet>> setPetPinRemote({
    required int petId,
    required bool isPinned,
    String note = '',
  }) async {
    final base = await getBaseUrl();
    return _execute<Pet>(
      () async => _client.patch(
        Uri.parse('$base/pets/$petId/pin'),
        headers: await _headers(),
        body: json.encode({'isPinned': isPinned, 'note': note}),
      ),
      (body) => Pet.fromJson((body as Map<String, dynamic>)['pet'] as Map<String, dynamic>),
    );
  }

  Future<ApiResult<List<PetMessage>>> fetchPetMessagesRemote(int petId) async {
    final base = await getBaseUrl();
    return _execute<List<PetMessage>>(
      () async => _client.get(
        Uri.parse('$base/pets/$petId/messages'),
        headers: await _headers(),
      ),
      (body) {
        final list = (body as Map<String, dynamic>)['messages'] as List<dynamic>? ?? [];
        return list.whereType<Map<String, dynamic>>().map(PetMessage.fromJson).toList();
      },
    );
  }

  Future<ApiResult<PetMessage>> sendPetMessageRemote({
    required int petId,
    required String body,
  }) async {
    final base = await getBaseUrl();
    return _execute<PetMessage>(
      () async => _client.post(
        Uri.parse('$base/pets/$petId/messages'),
        headers: await _headers(),
        body: json.encode({'body': body}),
      ),
      (resBody) => PetMessage.fromJson(
        (resBody as Map<String, dynamic>)['message'] as Map<String, dynamic>,
      ),
    );
  }

  Future<ApiResult<bool>> markPetMessagesReadRemote(int petId) async {
    final base = await getBaseUrl();
    return _execute<bool>(
      () async => _client.post(
        Uri.parse('$base/pets/$petId/messages/read'),
        headers: await _headers(),
        body: '{}',
      ),
      (_) => true,
    );
  }

  Future<ApiResult<SupportTicket>> submitSupportTicketRemote({
    required String category,
    required String title,
    required String description,
    String appVersion = '2.3.0',
    String platform = '',
  }) async {
    final base = await getBaseUrl();
    return _execute<SupportTicket>(
      () async => _client.post(
        Uri.parse('$base/feedback'),
        headers: await _headers(),
        body: json.encode({
          'category': category,
          'title': title,
          'description': description,
          'appVersion': appVersion,
          'platform': platform,
        }),
      ),
      (body) => SupportTicket.fromJson(
        (body as Map<String, dynamic>)['ticket'] as Map<String, dynamic>,
      ),
    );
  }

  Future<ApiResult<List<SupportTicket>>> fetchMySupportTicketsRemote() async {
    final base = await getBaseUrl();
    return _execute<List<SupportTicket>>(
      () async => _client.get(
        Uri.parse('$base/feedback/mine'),
        headers: await _headers(),
      ),
      (body) {
        final list =
            (body as Map<String, dynamic>)['tickets'] as List<dynamic>? ?? [];
        return list
            .whereType<Map<String, dynamic>>()
            .map(SupportTicket.fromJson)
            .toList();
      },
    );
  }

  Future<ApiResult<bool>> sendTelemetryEventRemote({
    String level = 'error',
    required String errorType,
    required String message,
    String stackExcerpt = '',
    String route = '',
    String appVersion = '2.3.0',
    String platform = '',
  }) async {
    final base = await getBaseUrl();
    return _execute<bool>(
      () async => _client.post(
        Uri.parse('$base/telemetry'),
        headers: await _headers(),
        body: json.encode({
          'level': level,
          'errorType': errorType,
          'message': message,
          'stackExcerpt': stackExcerpt,
          'route': route,
          'appVersion': appVersion,
          'platform': platform,
        }),
      ),
      (_) => true,
    );
  }
}
