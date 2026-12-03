import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

abstract class LocalNotificationGateway {
  Future<void> initialize();
  Future<bool> requestPermission();
  Future<void> showImmediate({
    required int id,
    required String title,
    required String body,
    String? payload,
  });
  Future<void> zonedSchedule({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledLocal,
    String? payload,
  });
  Future<void> cancelAllForUser(List<int> ids);
  Future<void> cancelAll();
}

class FlutterLocalNotificationAdapter implements LocalNotificationGateway {
  static const String _channelId = 'ficha_pet_alerts';
  static const String _channelName = 'Notificaciones Ficha Pet';
  static const String _channelDescription =
      'Alertas de vacunas, desparasitaciones, tratamientos y mensajes clínicos';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  bool get _isUnsupportedOrTest =>
      kIsWeb ||
      Platform.environment.containsKey('FLUTTER_TEST') ||
      (!Platform.isAndroid && !Platform.isIOS);

  NotificationDetails get _notificationDetails => const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.max,
          priority: Priority.max,
          playSound: true,
          enableVibration: true,
          ticker: 'Ficha Pet',
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

  @override
  Future<void> initialize() async {
    if (_initialized || _isUnsupportedOrTest) return;
    try {
      tz_data.initializeTimeZones();
      try {
        final tzInfo = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(tzInfo.identifier));
      } catch (_) {}

      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const settings = InitializationSettings(
        android: androidInit,
        iOS: darwinInit,
      );
      await _plugin.initialize(settings: settings);

      if (!kIsWeb && Platform.isAndroid) {
        final androidImpl = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        await androidImpl?.createNotificationChannel(
          const AndroidNotificationChannel(
            _channelId,
            _channelName,
            description: _channelDescription,
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );
      }

      _initialized = true;
    } on MissingPluginException {
      // No-op in headless widget tests
    } catch (e) {
      debugPrint('Notification init error: $e');
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (_isUnsupportedOrTest) return true;
    await initialize();
    try {
      if (Platform.isAndroid) {
        final androidImpl = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        return (await androidImpl?.requestNotificationsPermission()) ?? true;
      }
      if (Platform.isIOS) {
        final iosImpl = _plugin.resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>();
        return (await iosImpl?.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            )) ??
            false;
      }
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('Permission error: $e');
    }
    return true;
  }

  @override
  Future<void> showImmediate({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    if (_isUnsupportedOrTest) return;
    await initialize();
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: _notificationDetails,
        payload: payload,
      );
    } on MissingPluginException {
      // No-op in headless tests
    }
  }

  @override
  Future<void> zonedSchedule({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledLocal,
    String? payload,
  }) async {
    if (_isUnsupportedOrTest) return;
    await initialize();
    try {
      final tzTime = tz.TZDateTime.from(scheduledLocal, tz.local);
      await _plugin.zonedSchedule(
        id: id,
        scheduledDate: tzTime,
        notificationDetails: _notificationDetails,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: title,
        body: body,
        payload: payload,
      );
    } on MissingPluginException {
      // No-op in headless tests
    }
  }

  @override
  Future<void> cancelAllForUser(List<int> ids) async {
    if (_isUnsupportedOrTest) return;
    await initialize();
    try {
      for (final id in ids) {
        await _plugin.cancel(id: id);
      }
    } on MissingPluginException {
      // No-op
    }
  }

  @override
  Future<void> cancelAll() async {
    if (_isUnsupportedOrTest) return;
    await initialize();
    try {
      await _plugin.cancelAll();
    } on MissingPluginException {
      // No-op
    }
  }
}
