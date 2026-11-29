// Phase 4P: Focused unit tests for PhotographerRequest models and service.
// Tests serialization/deserialization and service HTTP contract without
// requiring a live server (uses MockClient from package:http/testing.dart).

import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lumen_studio/app/models/photographer_request.dart';
import 'package:lumen_studio/app/services/photographer_request_service.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

PhotographerRequest _sampleRequest({
  String id = 'req1',
  String status = 'open',
  int responsesCount = 0,
  bool hasUserResponded = false,
  List<PhotographerResponse>? responses,
}) {
  return PhotographerRequest(
    id: id,
    requesterId: 'user1',
    requesterUsername: 'studio_one',
    requesterStudioName: 'Studio One',
    title: 'Need Drone Operator + LED Wall',
    requirements: ['Drone Operator', 'LED Screens'],
    description: 'Full-day wedding shoot in Jaipur requiring drone footage and LED wall setup.',
    eventDate: '2026-12-25',
    eventTime: '09:00',
    budget: '₹20,000',
    location: const RequestLocation(
      name: 'Jaipur',
      displayName: 'Jaipur, Rajasthan',
      latitude: 26.9124,
      longitude: 75.7873,
      city: 'Jaipur',
      state: 'Rajasthan',
      district: 'Jaipur',
      country: 'India',
    ),
    status: status,
    responsesCount: responsesCount,
    hasUserResponded: hasUserResponded,
    responses: responses,
    createdAt: DateTime.parse('2026-11-01T10:00:00.000Z'),
  );
}

PhotographerResponse _sampleResponse({
  String id = 'resp1',
  String status = 'submitted',
}) {
  return PhotographerResponse(
    id: id,
    photographerId: 'user2',
    photographerUsername: 'cam_pro',
    photographerStudioName: 'CamPro Studio',
    photographerCity: 'Delhi',
    photographerPhone: '9000000000',
    availability: 'Full day on 25 Dec',
    equipment: 'DJI Mavic 3 Pro, P3 LED Wall',
    services: 'Drone footage + LED setup',
    priceQuote: '₹18,000',
    notes: 'Portfolio: campro.in',
    status: status,
    createdAt: DateTime.parse('2026-11-02T12:00:00.000Z'),
  );
}

Map<String, dynamic> _sampleRequestJson({
  String id = 'req1',
  String status = 'open',
  int responsesCount = 0,
}) => {
  '_id': id,
  'requesterId': 'user1',
  'requesterUsername': 'studio_one',
  'requesterStudioName': 'Studio One',
  'title': 'Need Drone Operator + LED Wall',
  'requirements': ['Drone Operator', 'LED Screens'],
  'description': 'Full-day wedding shoot in Jaipur requiring drone footage and LED wall setup.',
  'eventDate': '2026-12-25',
  'eventTime': '09:00',
  'budget': '₹20,000',
  'location': {
    'placeId': '',
    'name': 'Jaipur',
    'displayName': 'Jaipur, Rajasthan',
    'latitude': 26.9124,
    'longitude': 75.7873,
    'city': 'Jaipur',
    'state': 'Rajasthan',
    'district': 'Jaipur',
    'country': 'India',
  },
  'status': status,
  'responsesCount': responsesCount,
  'hasUserResponded': false,
  'createdAt': '2026-11-01T10:00:00.000Z',
};

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  group('RequestLocation — serialization', () {
    test('fromJson parses all fields correctly', () {
      const json = {
        'placeId': 'ChIJLbZ-NFX9DDkRzk0zjRaIBnk',
        'name': 'Jaipur',
        'displayName': 'Jaipur, Rajasthan',
        'latitude': 26.9124,
        'longitude': 75.7873,
        'city': 'Jaipur',
        'district': 'Jaipur',
        'state': 'Rajasthan',
        'country': 'India',
      };
      final loc = RequestLocation.fromJson(json);
      expect(loc.placeId, 'ChIJLbZ-NFX9DDkRzk0zjRaIBnk');
      expect(loc.name, 'Jaipur');
      expect(loc.displayName, 'Jaipur, Rajasthan');
      expect(loc.latitude, closeTo(26.9124, 0.0001));
      expect(loc.longitude, closeTo(75.7873, 0.0001));
      expect(loc.city, 'Jaipur');
      expect(loc.state, 'Rajasthan');
      expect(loc.country, 'India');
    });

    test('fromJson sets defaults for missing optional fields', () {
      final loc = RequestLocation.fromJson({
        'name': 'Anywhere',
        'latitude': 10.0,
        'longitude': 20.0,
      });
      expect(loc.placeId, '');
      expect(loc.displayName, 'Anywhere');
      expect(loc.city, isNull);
      expect(loc.state, isNull);
      expect(loc.country, 'India');
    });

    test('toJson → fromJson roundtrip is lossless', () {
      const original = RequestLocation(
        placeId: 'place123',
        name: 'Mumbai',
        displayName: 'Mumbai, Maharashtra',
        latitude: 19.076,
        longitude: 72.877,
        city: 'Mumbai',
        district: 'Mumbai Suburban',
        state: 'Maharashtra',
        country: 'India',
      );
      final json = original.toJson();
      final parsed = RequestLocation.fromJson(json);
      expect(parsed.placeId, original.placeId);
      expect(parsed.name, original.name);
      expect(parsed.displayName, original.displayName);
      expect(parsed.latitude, original.latitude);
      expect(parsed.longitude, original.longitude);
      expect(parsed.city, original.city);
      expect(parsed.district, original.district);
      expect(parsed.state, original.state);
    });
  });

  group('PhotographerResponse — serialization', () {
    test('fromJson parses all fields', () {
      final resp = _sampleResponse();
      final json = resp.toJson();
      final parsed = PhotographerResponse.fromJson(json);
      expect(parsed.id, resp.id);
      expect(parsed.photographerUsername, resp.photographerUsername);
      expect(parsed.equipment, resp.equipment);
      expect(parsed.priceQuote, resp.priceQuote);
      expect(parsed.status, resp.status);
    });

    test('fromJson handles _id field (MongoDB ID)', () {
      final json = {
        '_id': 'mongoId123',
        'photographerId': 'p1',
        'photographerUsername': 'photog1',
        'photographerStudioName': 'S1',
        'photographerCity': 'Delhi',
        'photographerPhone': '9000000000',
        'availability': 'Full day',
        'equipment': '',
        'services': '',
        'priceQuote': '',
        'notes': '',
        'status': 'submitted',
        'createdAt': '2026-11-10T08:00:00.000Z',
      };
      final parsed = PhotographerResponse.fromJson(json);
      expect(parsed.id, 'mongoId123');
    });
  });

  group('PhotographerRequest — serialization & helpers', () {
    test('fromJson parses all fields correctly', () {
      final json = _sampleRequestJson();
      final req = PhotographerRequest.fromJson(json);
      expect(req.id, 'req1');
      expect(req.title, 'Need Drone Operator + LED Wall');
      expect(req.requirements, containsAll(['Drone Operator', 'LED Screens']));
      expect(req.location.city, 'Jaipur');
      expect(req.eventDate, '2026-12-25');
      expect(req.budget, '₹20,000');
      expect(req.status, 'open');
    });

    test('status helpers: isOpen, isAccepted, isClosed', () {
      final open = _sampleRequest(status: 'open');
      final responses = _sampleRequest(status: 'responses');
      final accepted = _sampleRequest(status: 'accepted');
      final closed = _sampleRequest(status: 'closed');
      final cancelled = _sampleRequest(status: 'cancelled');

      expect(open.isOpen, isTrue);
      expect(open.isAccepted, isFalse);
      expect(open.isClosed, isFalse);

      expect(responses.isOpen, isTrue);
      expect(responses.isClosed, isFalse);

      expect(accepted.isAccepted, isTrue);
      expect(accepted.isOpen, isFalse);

      expect(closed.isClosed, isTrue);
      expect(cancelled.isClosed, isTrue);
    });

    test('fromJson parses nested responses list', () {
      final json = {
        ..._sampleRequestJson(status: 'responses', responsesCount: 1),
        'responses': [
          {
            '_id': 'resp1',
            'photographerId': 'user2',
            'photographerUsername': 'cam_pro',
            'photographerStudioName': 'CamPro',
            'photographerCity': 'Delhi',
            'photographerPhone': '9000000000',
            'availability': 'Full day',
            'equipment': 'DJI Drone',
            'services': '',
            'priceQuote': '₹15,000',
            'notes': '',
            'status': 'submitted',
            'createdAt': '2026-11-05T10:00:00.000Z',
          }
        ],
      };
      final req = PhotographerRequest.fromJson(json);
      expect(req.responses, isNotNull);
      expect(req.responses!.length, 1);
      expect(req.responses!.first.photographerUsername, 'cam_pro');
      expect(req.responses!.first.priceQuote, '₹15,000');
    });

    test('toJson → fromJson roundtrip preserves all fields', () {
      final original = _sampleRequest(responsesCount: 2);
      final json = original.toJson();
      final parsed = PhotographerRequest.fromJson(json);
      expect(parsed.id, original.id);
      expect(parsed.title, original.title);
      expect(parsed.requirements, original.requirements);
      expect(parsed.budget, original.budget);
      expect(parsed.eventDate, original.eventDate);
      expect(parsed.eventTime, original.eventTime);
      expect(parsed.responsesCount, original.responsesCount);
      expect(parsed.location.latitude, original.location.latitude);
    });
  });

  group('PhotographerRequestService — HTTP contract', () {
    test('createRequest calls POST and returns PhotographerRequest', () async {
      final created = _sampleRequestJson(id: 'new1');
      final client = MockClient((req) async {
        expect(req.method, 'POST');
        expect(req.url.path, contains('photographer-requests'));
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['title'], 'Need Drone Operator + LED Wall');
        return http.Response(
          jsonEncode({'success': true, 'request': created}),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = PhotographerRequestService(client: client);
      final result = await service.createRequest(
        token: 'test_token',
        title: 'Need Drone Operator + LED Wall',
        description: 'Full-day event shoot.',
        eventDate: '2026-12-25',
        location: const RequestLocation(
          name: 'Jaipur',
          displayName: 'Jaipur, Rajasthan',
          latitude: 26.9124,
          longitude: 75.7873,
        ),
        requirements: ['Drone Operator'],
      );
      expect(result.id, 'new1');
      expect(result.title, 'Need Drone Operator + LED Wall');
    });

    test('getNearbyRequests calls GET with correct query params', () async {
      final requestList = [_sampleRequestJson(id: 'r1'), _sampleRequestJson(id: 'r2')];
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        expect(req.url.path, contains('nearby'));
        expect(req.url.queryParameters['lat'], '26.9124');
        expect(req.url.queryParameters['city'], 'Jaipur');
        return http.Response(
          jsonEncode({'success': true, 'requests': requestList}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = PhotographerRequestService(client: client);
      final results = await service.getNearbyRequests(
        token: 'test_token',
        latitude: 26.9124,
        longitude: 75.7873,
        city: 'Jaipur',
        state: 'Rajasthan',
      );
      expect(results.length, 2);
      expect(results.first.id, 'r1');
    });

    test('getMyRequests returns list of requests', () async {
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        expect(req.url.path, contains('my'));
        return http.Response(
          jsonEncode({'success': true, 'requests': [_sampleRequestJson()]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = PhotographerRequestService(client: client);
      final results = await service.getMyRequests(token: 'test_token');
      expect(results.length, 1);
    });

    test('submitResponse returns updated PhotographerRequest', () async {
      final responseJson = {
        '_id': 'resp1',
        'photographerId': 'user2',
        'photographerUsername': 'cam_pro',
        'photographerStudioName': 'CamPro',
        'photographerCity': 'Delhi',
        'photographerPhone': '9000000000',
        'availability': 'Full day on 25 Dec',
        'equipment': 'DJI Mavic 3',
        'services': '',
        'priceQuote': '₹18,000',
        'notes': '',
        'status': 'submitted',
        'createdAt': '2026-11-15T08:00:00.000Z',
      };

      var callCount = 0;
      final client = MockClient((req) async {
        callCount++;
        if (req.method == 'POST') {
          return http.Response(
            jsonEncode({'success': true, 'response': responseJson}),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        // Fallback GET for getRequestById
        return http.Response(
          jsonEncode({'success': true, 'request': _sampleRequestJson(status: 'responses', responsesCount: 1)}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = PhotographerRequestService(client: client);
      final result = await service.submitResponse(
        token: 'test_token',
        requestId: 'req1',
        availability: 'Full day on 25 Dec',
        equipment: 'DJI Mavic 3',
        priceQuote: '₹18,000',
      );
      expect(result, isA<PhotographerRequest>());
      expect(callCount, greaterThanOrEqualTo(1));
    });

    test('acceptResponse calls POST to accept endpoint and returns updated request', () async {
      final acceptedJson = _sampleRequestJson(status: 'accepted');
      acceptedJson['acceptedResponseId'] = 'resp1';

      final client = MockClient((req) async {
        expect(req.method, 'POST');
        expect(req.url.path, contains('accept'));
        return http.Response(
          jsonEncode({'success': true, 'request': acceptedJson}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = PhotographerRequestService(client: client);
      final result = await service.acceptResponse(
        token: 'test_token',
        requestId: 'req1',
        responseId: 'resp1',
      );
      expect(result.status, 'accepted');
      expect(result.acceptedResponseId, 'resp1');
    });

    test('updateStatus calls PATCH and returns updated request', () async {
      final closedJson = _sampleRequestJson(status: 'closed');

      final client = MockClient((req) async {
        expect(req.method, 'PATCH');
        expect(req.url.path, contains('status'));
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['status'], 'closed');
        return http.Response(
          jsonEncode({'success': true, 'request': closedJson}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = PhotographerRequestService(client: client);
      final result = await service.updateStatus(
        token: 'test_token',
        requestId: 'req1',
        status: 'closed',
      );
      expect(result.status, 'closed');
      expect(result.isClosed, isTrue);
    });

    test('createRequest throws on server error', () async {
      final client = MockClient((req) async {
        return http.Response(
          jsonEncode({'success': false, 'message': 'Request title is required.'}),
          400,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = PhotographerRequestService(client: client);
      expect(
        () => service.createRequest(
          token: 'test_token',
          title: '',
          description: 'desc',
          eventDate: '2026-12-25',
          location: const RequestLocation(name: 'X', displayName: 'X', latitude: 0, longitude: 0),
        ),
        throwsException,
      );
    });
  });
}
