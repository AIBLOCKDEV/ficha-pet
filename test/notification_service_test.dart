import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/local_notification_adapter.dart';
import 'package:ficha_pet/services/media_storage_service.dart';
import 'package:ficha_pet/services/notification_service.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';
import 'package:ficha_pet/services/storage_service.dart';
import 'package:ficha_pet/utils/date_utils.dart';

class FakeNotificationGateway implements LocalNotificationGateway {
  int initializeCalls = 0;
  int requestPermissionCalls = 0;
  int cancelAllCalls = 0;
  final List<int> cancelledIds = [];
  final List<Map<String, dynamic>> immediateShown = [];
  final List<Map<String, dynamic>> scheduled = [];

  @override
  Future<void> initialize() async {
    initializeCalls += 1;
  }

  @override
  Future<bool> requestPermission() async {
    requestPermissionCalls += 1;
    return true;
  }

  @override
  Future<void> showImmediate({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    immediateShown.add({
      'id': id,
      'title': title,
      'body': body,
      'payload': payload,
    });
  }

  @override
  Future<void> zonedSchedule({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledLocal,
    String? payload,
  }) async {
    scheduled.add({
      'id': id,
      'title': title,
      'body': body,
      'scheduledLocal': scheduledLocal,
      'payload': payload,
    });
  }

  @override
  Future<void> cancelAllForUser(List<int> ids) async {
    cancelledIds.addAll(ids);
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls += 1;
    scheduled.clear();
  }
}

Pet _petWithDates({
  required int id,
  required String name,
  String nextVaccine = '',
  String nextDeworming = '',
}) {
  return Pet.empty().copyWith(
    id: id,
    name: name,
    type: 'dog',
    gender: 'male',
    chip: 'no',
    nextVaccineDate: nextVaccine,
    nextDewormingDate: nextDeworming,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('buildPlannedSchedule schedules upcoming milestones within advanceDays at 09:00 local time', () {
    final gateway = FakeNotificationGateway();
    final service = NotificationService(gateway: gateway);
    final now = DateTime(2026, 11, 30, 8, 0);
    final due = now.add(const Duration(days: 20));

    final planned = service.buildPlannedSchedule(
      pets: [
        _petWithDates(
          id: 101,
          name: 'Toby',
          nextVaccine: formatDateForInput(due),
        ),
      ],
      advanceDays: 14,
      nowOverride: now,
    );

    expect(planned.length, 6);
    for (final item in planned) {
      expect(item.scheduledLocal.hour, 9);
      expect(item.scheduledLocal.minute, 0);
      expect(item.scheduledLocal.isAfter(now), isTrue);
    }
    final triggerDates = planned
        .map((e) => formatDateForInput(e.scheduledLocal))
        .toList();
    expect(triggerDates, [
      formatDateForInput(due.subtract(const Duration(days: 14))),
      formatDateForInput(due.subtract(const Duration(days: 7))),
      formatDateForInput(due.subtract(const Duration(days: 3))),
      formatDateForInput(due.subtract(const Duration(days: 2))),
      formatDateForInput(due.subtract(const Duration(days: 1))),
      formatDateForInput(due),
    ]);
  });

  test('buildPlannedSchedule schedules 10 rolling 48h occurrences for overdue events', () {
    final gateway = FakeNotificationGateway();
    final service = NotificationService(gateway: gateway);
    final now = DateTime(2026, 11, 30, 10, 0); // past 09:00 -> starts tomorrow or +2d
    final overdueDate = now.subtract(const Duration(days: 3));

    final planned = service.buildPlannedSchedule(
      pets: [
        _petWithDates(
          id: 202,
          name: 'Rocky',
          nextVaccine: formatDateForInput(overdueDate),
        ),
      ],
      advanceDays: 14,
      nowOverride: now,
    );

    expect(planned.length, 10);
    for (var i = 1; i < planned.length; i++) {
      final diff = planned[i].scheduledLocal.difference(planned[i - 1].scheduledLocal);
      expect(diff.inHours, 48);
    }
  });

  test('Review Focus #3: rescheduleAllForUser caps scheduled OS notifications at <= 60 prioritizing nearest triggers', () async {
    final gateway = FakeNotificationGateway();
    final service = NotificationService(gateway: gateway);
    final now = DateTime.now();

    final pets = List.generate(
      8,
      (i) => _petWithDates(
        id: 1000 + i,
        name: 'Pet$i',
        nextVaccine: formatDateForInput(now.subtract(Duration(days: i + 1))),
        nextDeworming: formatDateForInput(now.subtract(Duration(days: i + 2))),
      ),
    );

    final count = await service.rescheduleAllForUser(
      userId: 'usr_many',
      pets: pets,
      advanceDays: 14,
      pushEnabled: true,
    );

    expect(count, 60);
    expect(gateway.scheduled.length, 60);
    expect(gateway.cancelAllCalls, greaterThanOrEqualTo(1));

    // When disabled, cancels everything and schedules 0
    final disabledCount = await service.rescheduleAllForUser(
      userId: 'usr_many',
      pets: pets,
      advanceDays: 14,
      pushEnabled: false,
    );
    expect(disabledCount, 0);
    expect(gateway.scheduled, isEmpty);
  });

  test('triggerTestPushNow requests permission and dispatches immediate notification', () async {
    final gateway = FakeNotificationGateway();
    final service = NotificationService(gateway: gateway);
    final now = DateTime.now();

    final sent = await service.triggerTestPushNow(
      userId: 'usr_1',
      pets: [
        _petWithDates(
          id: 500,
          name: 'Luna',
          nextVaccine: formatDateForInput(now.subtract(const Duration(days: 2))),
        ),
      ],
      advanceDays: 14,
      pushEnabled: true,
    );

    expect(sent.length, 1);
    expect(gateway.requestPermissionCalls, 1);
    expect(gateway.immediateShown.length, 1);
    expect(gateway.immediateShown.first['title'], contains('Luna'));
  });

  test('schedules prescription sub-daily alarms capped <= 60 for owner only and deduplicates incoming messages', () async {
    SharedPreferences.setMockInitialValues({});
    final gateway = FakeNotificationGateway();
    final service = NotificationService(gateway: gateway);
    final now = DateTime.now();

    final petWithRx = _petWithDates(id: 601, name: 'Max').copyWith(
      prescriptions: [
        Prescription(
          id: 'rx_1',
          vetId: 'usr_vet',
          vetName: 'Dra. Gómez',
          clinicName: 'Clínica Norte',
          diagnosis: 'Otitis',
          items: [
            PrescriptionItem(
              id: 'i_active',
              medicine: 'Gotas óticas',
              dose: '3 gotas',
              intervalHours: 4,
              durationDays: 30,
              isActive: true,
            ),
            PrescriptionItem(
              id: 'i_inactive',
              medicine: 'Curación pausada',
              intervalHours: 6,
              durationDays: 10,
              isActive: false,
            ),
            PrescriptionItem(
              id: 'i_zero',
              medicine: 'Limpiar herida',
              intervalHours: 0,
              durationDays: 10,
              isActive: true,
            ),
          ],
          createdAt: now.toUtc().toIso8601String(),
          updatedAt: now.toUtc().toIso8601String(),
        ),
      ],
    );

    final ownerCount = await service.rescheduleAllForUser(
      userId: 'usr_owner',
      pets: [petWithRx],
      advanceDays: 14,
      pushEnabled: true,
      isVet: false,
    );
    expect(ownerCount, inInclusiveRange(1, 60));
    expect(
      gateway.scheduled.any((s) => (s['title'] as String).contains('Gotas óticas')),
      isTrue,
    );
    expect(
      gateway.scheduled.any((s) => (s['title'] as String).contains('Curación pausada')),
      isFalse,
    );
    expect(
      gateway.scheduled.any((s) => (s['title'] as String).contains('Limpiar herida')),
      isFalse,
    );

    // Veterinarian should NOT receive owner treatment alarms on device
    final vetCount = await service.rescheduleAllForUser(
      userId: 'usr_vet',
      pets: [petWithRx],
      advanceDays: 14,
      pushEnabled: true,
      isVet: true,
    );
    expect(vetCount, 0);

    // Incoming message alert deduplication
    const incoming = PetMessage(
      id: 'msg_alert_1',
      petId: 601,
      senderId: 'usr_vet',
      senderName: 'Dra. Gómez',
      senderRole: 'vet',
      body: 'Recuerda aplicar las gotas hoy',
      readBy: ['usr_vet'],
      createdAt: '2026-12-02T10:00:00Z',
    );
    final first = await service.dispatchIncomingMessageAlert(
      userId: 'usr_owner',
      message: incoming,
      petName: 'Max',
      pushEnabled: true,
    );
    final second = await service.dispatchIncomingMessageAlert(
      userId: 'usr_owner',
      message: incoming,
      petName: 'Max',
      pushEnabled: true,
    );
    expect(first, isTrue);
    expect(second, isFalse);
    expect(gateway.immediateShown.length, 1);
  });

  test('PetProvider.setActiveUser requests OS notification permission on login when pushEnabled is true', () async {
    SharedPreferences.setMockInitialValues({});
    final tempDir = Directory.systemTemp.createTempSync('fp_notif_perm_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    final gateway = FakeNotificationGateway();
    final service = NotificationService(gateway: gateway);
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = ApiService(
      client: MockClient((_) async => http.Response('{"pets":[],"activePetIds":[],"deletedIds":[],"messages":[]}', 200)),
      sessionStorage: session,
    );
    final provider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
      notificationService: service,
    );

    const user = AppUser(
      id: 'usr_perm_1',
      name: 'Renny',
      email: 'renny@test.com',
      role: 'owner',
      pushEnabled: true,
      createdAt: '2026-12-01T10:00:00Z',
    );
    await provider.setActiveUser(user);
    expect(gateway.requestPermissionCalls, 1);
  });
}
