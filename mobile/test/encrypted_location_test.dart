// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumen_studio/app/models/encrypted_location.dart';
import 'package:lumen_studio/app/services/encrypted_location_service.dart';
import 'package:lumen_studio/app/services/local_message_store.dart';
import 'package:lumen_studio/app/services/olm_message_crypto_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ── In-memory SecureStorageAdapter for tests ──────────────────────────────────

class _InMemorySecureAdapter implements SecureStorageAdapter {
  final Map<String, String> _data = {};

  @override
  Future<void> write({required String key, required String value}) async {
    _data[key] = value;
  }

  @override
  Future<String?> read({required String key}) async => _data[key];

  @override
  Future<void> delete({required String key}) async {
    _data.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    _data.clear();
  }
}

OlmCiphertextEnvelope _dummyEnvelope() {
  return const OlmCiphertextEnvelope(
    version: 1,
    algorithm: 'm.olm.v1.curve25519-aes-sha2',
    messageType: 1,
    ciphertext: 'dummy_ciphertext_base64',
    sessionId: 'dummy_session_id',
    senderUserId: 'alice',
    senderDeviceId: 'alice_device_1',
    recipientUserId: 'bob',
    recipientDeviceId: 'bob_device_1',
    senderCurve25519Key: 'dummy_curve25519_key',
  );
}

LocalMessageStore _makeStore() {
  SharedPreferences.setMockInitialValues({});
  return LocalMessageStore(secureStorage: _InMemorySecureAdapter());
}

void main() {
  group('EncryptedLocation Model', () {
    test('validates coordinate boundaries accurately', () {
      final valid = EncryptedLocation(
        latitude: 37.7749,
        longitude: -122.4194,
        timestamp: DateTime.utc(2026, 1, 1),
        label: 'San Francisco',
      );
      expect(valid.isValid, isTrue);

      final boundaryValid = EncryptedLocation(
        latitude: -90.0,
        longitude: 180.0,
        timestamp: DateTime.utc(2026, 1, 1),
      );
      expect(boundaryValid.isValid, isTrue);

      final invalidLat = EncryptedLocation(
        latitude: 91.0,
        longitude: 0.0,
        timestamp: DateTime.utc(2026, 1, 1),
      );
      expect(invalidLat.isValid, isFalse);

      final invalidLng = EncryptedLocation(
        latitude: 0.0,
        longitude: -180.5,
        timestamp: DateTime.utc(2026, 1, 1),
      );
      expect(invalidLng.isValid, isFalse);
    });

    test('generates expected geo and map URIs without leaking extra data', () {
      final loc = EncryptedLocation(
        latitude: 40.7128,
        longitude: -74.0060,
        timestamp: DateTime.utc(2026, 1, 1),
        label: 'City Hall',
      );

      final geoUri = loc.toGeoUri();
      expect(geoUri.scheme, equals('geo'));
      expect(geoUri.path, equals('40.7128,-74.006'));
      expect(geoUri.queryParameters['q'], contains('City Hall'));

      final webUri = loc.toMapWebUri();
      expect(webUri.scheme, equals('https'));
      expect(webUri.host, equals('www.google.com'));
      expect(webUri.queryParameters['query'], equals('40.7128,-74.006'));

      final osmUri = loc.toOpenStreetMapUri();
      expect(osmUri.scheme, equals('https'));
      expect(osmUri.host, equals('www.openstreetmap.org'));
      expect(osmUri.queryParameters['mlat'], equals('40.7128'));
      expect(osmUri.queryParameters['mlon'], equals('-74.006'));
    });

    test('formattedCoordinates formats Cardinal directions correctly', () {
      final northEast = EncryptedLocation(
        latitude: 12.3456,
        longitude: 78.9101,
        timestamp: DateTime.now(),
      );
      expect(northEast.formattedCoordinates, equals('12.3456° N, 78.9101° E'));

      final southWest = EncryptedLocation(
        latitude: -33.8688,
        longitude: -151.2093,
        timestamp: DateTime.now(),
      );
      expect(southWest.formattedCoordinates, equals('33.8688° S, 151.2093° W'));
    });

    test('toJson and fromJson serialize and restore all properties faithfully', () {
      final original = EncryptedLocation(
        latitude: 51.5074,
        longitude: -0.1278,
        timestamp: DateTime.utc(2026, 5, 20, 10, 30),
        label: 'Trafalgar Square',
        accuracy: 4.5,
      );

      final json = original.toJson();
      final restored = EncryptedLocation.fromJson(json);

      expect(restored.latitude, equals(original.latitude));
      expect(restored.longitude, equals(original.longitude));
      expect(restored.timestamp, equals(original.timestamp));
      expect(restored.label, equals(original.label));
      expect(restored.accuracy, equals(original.accuracy));
      expect(restored.isValid, isTrue);
    });
  });

  group('LocalMessageStore — Location Persistence', () {
    test('persists outgoing location message and loads it securely', () async {
      final store = _makeStore();

      final location = EncryptedLocation(
        latitude: 34.0522,
        longitude: -118.2437,
        timestamp: DateTime.utc(2026, 6, 1),
        label: 'Studio Lot B',
        accuracy: 10.0,
      );

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'alice',
        currentDeviceId: 'alice_phone',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_phone',
        conversationId: 'conv_location_1',
        clientMessageId: 'msg_loc_1',
        plaintext: '📍 Studio Lot B',
        envelope: _dummyEnvelope(),
        olmMessageType: 1,
        location: location,
      );

      expect(msg.location, isNotNull);
      expect(msg.location!.label, equals('Studio Lot B'));
      expect(msg.location!.latitude, equals(34.0522));
      expect(msg.location!.longitude, equals(-118.2437));

      final loaded = await store.getConversationMessages(
        userId: 'alice',
        conversationId: 'conv_location_1',
      );
      expect(loaded.length, equals(1));
      expect(loaded.first.location, isNotNull);
      expect(loaded.first.location!.label, equals('Studio Lot B'));
      expect(loaded.first.location!.latitude, equals(34.0522));
    });

    test('auto-parses incoming structured location JSON inside E2EE envelope', () async {
      final store = _makeStore();

      final locationPayload = jsonEncode({
        'body': '📍 Client Meeting Point',
        'location': {
          'latitude': 48.8566,
          'longitude': 2.3522,
          'timestamp': '2026-07-15T14:00:00.000Z',
          'label': 'Eiffel Tower Entrance',
          'accuracy': 3.2,
        },
      });

      final incoming = await store.persistIncomingAfterDecryption(
        currentUserId: 'alice',
        currentDeviceId: 'alice_phone',
        clientMessageId: 'client_incoming_loc_1',
        serverMessageId: 'srv_msg_loc_1',
        conversationId: 'conv_location_2',
        senderUserId: 'bob',
        senderDeviceId: 'bob_phone',
        plaintext: locationPayload,
        olmMessageType: 1,
      );

      expect(incoming.body, equals('📍 Client Meeting Point'));
      expect(incoming.location, isNotNull);
      expect(incoming.location!.latitude, equals(48.8566));
      expect(incoming.location!.longitude, equals(2.3522));
      expect(incoming.location!.label, equals('Eiffel Tower Entrance'));
      expect(incoming.location!.accuracy, equals(3.2));

      final loaded = await store.getConversationMessages(
        userId: 'alice',
        conversationId: 'conv_location_2',
      );
      expect(loaded.length, equals(1));
      expect(loaded.first.location, isNotNull);
      expect(loaded.first.location!.latitude, equals(48.8566));
    });

    test('auto-parses incoming group location message inside Megolm envelope', () async {
      final store = _makeStore();

      final groupLocationPayload = jsonEncode({
        'body': '📍 Production Location',
        'location': {
          'latitude': 25.2048,
          'longitude': 55.2708,
          'timestamp': '2026-08-01T08:00:00.000Z',
          'label': 'Set Stage 3',
        },
      });

      final incomingGroupMsg = await store.persistIncomingGroupMessageAfterDecryption(
        currentUserId: 'alice',
        currentDeviceId: 'alice_phone',
        groupId: 'grp_production_crew',
        senderUserId: 'director_carol',
        senderDeviceId: 'carol_pad',
        clientMessageId: 'client_grp_loc_9',
        serverMessageId: 'srv_grp_loc_9',
        plaintext: groupLocationPayload,
        sessionId: 'megolm_session_1',
        epoch: 2,
      );

      expect(incomingGroupMsg.location, isNotNull);
      expect(incomingGroupMsg.location!.label, equals('Set Stage 3'));
      expect(incomingGroupMsg.location!.latitude, equals(25.2048));
      expect(incomingGroupMsg.isGroup, isTrue);

      final loaded = await store.getConversationMessages(
        userId: 'alice',
        conversationId: 'grp_production_crew',
      );
      expect(loaded.length, equals(1));
      expect(loaded.first.location, isNotNull);
      expect(loaded.first.location!.label, equals('Set Stage 3'));
    });
  });

  group('EncryptedLocationService error handling', () {
    test('exception types preserve clean user-friendly messages', () {
      const permDenied = LocationPermissionDeniedException();
      expect(permDenied.toString(), contains('permission was denied'));

      const permPermDenied = LocationPermissionPermanentlyDeniedException();
      expect(permPermDenied.toString(), contains('permanently denied'));

      const serviceDisabled = LocationServiceDisabledException();
      expect(serviceDisabled.toString(), contains('services are disabled'));
    });
  });
}
