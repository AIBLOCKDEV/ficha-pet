import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:ficha_pet/services/api_service.dart';

class TelemetryService {
  static const int _maxEventsPerSession = 20;
  static const String appVersion = '2.4.0';

  final ApiService _apiService;
  final Set<String> _sentSignatures = <String>{};

  TelemetryService({ApiService? apiService})
      : _apiService = apiService ?? ApiService();

  static String scrubSensitiveText(String raw) {
    var out = raw.trim();
    if (out.isEmpty) return '';
    out = out.replaceAll(
      RegExp(r'Bearer\s+[A-Za-z0-9\-_\.]+', caseSensitive: false),
      'Bearer [REDACTED]',
    );
    out = out.replaceAll(
      RegExp(r'[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}', caseSensitive: false),
      '[REDACTED]',
    );
    out = out.replaceAllMapped(
      RegExp(
        r'("?(?:password|contraseñ?a|token|secret)"?\s*[:=]\s*)"?[^"\s,}]+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]',
    );
    return out;
  }

  static String currentPlatformName() {
    if (kIsWeb) return 'web';
    return Platform.operatingSystem;
  }

  Future<bool> captureError({
    required Object error,
    StackTrace? stackTrace,
    String route = '',
    String level = 'error',
  }) async {
    try {
      if (_sentSignatures.length >= _maxEventsPerSession) return false;
      final cleanMsg = scrubSensitiveText(error.toString());
      if (cleanMsg.isEmpty) return false;

      final typeName = error.runtimeType.toString();
      final sig = '$level::$typeName::$route::$cleanMsg';
      if (_sentSignatures.contains(sig)) return false;

      final token = await _apiService.getToken();
      if (token == null || token.isEmpty) return false;

      final cleanStack = stackTrace != null
          ? scrubSensitiveText(
              stackTrace.toString().split('\n').take(6).join('\n'),
            )
          : '';

      _sentSignatures.add(sig);
      final res = await _apiService.sendTelemetryEventRemote(
        level: level,
        errorType: typeName,
        message: cleanMsg.length > 600 ? cleanMsg.substring(0, 600) : cleanMsg,
        stackExcerpt:
            cleanStack.length > 1200 ? cleanStack.substring(0, 1200) : cleanStack,
        route: route,
        appVersion: appVersion,
        platform: currentPlatformName(),
      );
      return res.isOk;
    } catch (_) {
      return false;
    }
  }

  static void installGlobalErrorHandlers({TelemetryService? service}) {
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final telemetry = service ?? TelemetryService();
    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      telemetry.captureError(
        error: details.exception,
        stackTrace: details.stack,
        route: details.context?.toString() ?? 'FlutterError',
      );
      previousFlutterError?.call(details);
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      telemetry.captureError(
        error: error,
        stackTrace: stack,
        route: 'PlatformDispatcher',
        level: 'fatal',
      );
      return false;
    };
  }
}
