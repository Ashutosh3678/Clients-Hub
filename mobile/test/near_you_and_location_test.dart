import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lumen_studio/app/models/photographer_profile.dart';
import 'package:lumen_studio/app/models/user.dart';
import 'package:lumen_studio/app/providers/auth_provider.dart';
import 'package:lumen_studio/app/services/api_service.dart';
import 'package:lumen_studio/app/services/photographer_service.dart';
import 'package:lumen_studio/app/widgets/near_you_section.dart';

User user({double? lat, double? lng, String address = '', bool verified = false}) => User(
      id: 'u1',
      username: 'studio_user',
      phone: '9876543210',
      studioName: 'Flash Studio',
      email: 'studio@test.com',
      address: address,
      latitude: lat,
      longitude: lng,
      locationVerified: verified,
    );

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('legacy-user location detection', () {
    test('server flag marks a Google Maps location as verified on any device', () {
      final auth = AuthProvider()
        ..setUserForTesting(
          user(lat: 17.4, lng: 78.4, address: 'Begumpet, Hyderabad', verified: true),
          'tok',
          true,
          false, // nothing recorded on this device
        );
      expect(auth.isLocationVerified, isTrue);
      expect(auth.needsLocationUpdate, isFalse);
    });

    test('legacy users (coordinates but never picked on Google Maps) must update', () {
      final auth = AuthProvider()
        ..setUserForTesting(user(lat: 17.4, lng: 78.4, address: 'Old Typed Address'), 'tok', true, false);
      expect(auth.isLocationVerified, isFalse);
      expect(auth.needsLocationUpdate, isTrue);
    });

    test('a Google Maps pick recorded on this device still counts', () {
      final auth = AuthProvider()
        ..setUserForTesting(user(lat: 17.4, lng: 78.4, address: 'Begumpet'), 'tok', true, true);
      expect(auth.needsLocationUpdate, isFalse);
    });

    test('no location at all always needs an update, whatever the flags say', () {
      final auth = AuthProvider()..setUserForTesting(user(verified: true), 'tok', true, true);
      expect(auth.needsLocationUpdate, isTrue);
    });

    test('User parses and round-trips locationVerified', () {
      final u = User.fromJson({'id': 'x', 'username': 'y', 'phone': '', 'locationVerified': true});
      expect(u.locationVerified, isTrue);
      expect(User.fromJson(u.toJson()).locationVerified, isTrue);
      expect(User.fromJson({'id': 'x', 'username': 'y', 'phone': ''}).locationVerified, isFalse);
      expect(u.copyWith(locationVerified: false).locationVerified, isFalse);
    });
  });

  group('PhotographerService.nearMe', () {
    test('parses nearest photographers and the search radius', () async {
      late http.Request sent;
      final service = PhotographerService(
        api: ApiService(
          client: MockClient((r) async {
            sent = r;
            return http.Response(
              jsonEncode({
                'success': true,
                'radiusKm': 25,
                'photographers': [
                  {'id': 'p1', 'username': 'a', 'phone': '9000000001', 'studioName': 'Lens & Light', 'distanceKm': 3.9, 'ratingAverage': 4.5, 'ratingCount': 2},
                  {'id': 'p2', 'username': 'b', 'phone': '', 'studioName': 'Frame Co', 'distanceKm': 12.0},
                ],
              }),
              200,
            );
          }),
        ),
      );
      final result = await service.nearMe(token: 'tok');
      expect(sent.url.path, endsWith('/photographers/near-me'));
      expect(sent.headers['Authorization'], 'Bearer tok');
      expect(result.radiusKm, 25);
      expect(result.photographers.map((p) => p.studioName), ['Lens & Light', 'Frame Co']);
      expect(result.photographers.first.ratingAverage, 4.5);
    });

    test('409 LOCATION_REQUIRED surfaces as ApiException(409)', () async {
      final service = PhotographerService(
        api: ApiService(
          client: MockClient((_) async => http.Response(
                jsonEncode({'success': false, 'code': 'LOCATION_REQUIRED', 'message': 'Add your studio location'}),
                409,
              )),
        ),
      );
      expect(
        () => service.nearMe(token: 'tok'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 409)),
      );
    });
  });

  group('NearYouSection', () {
    const lens = PhotographerProfile(
      id: 'p1', username: 'a', phone: '9000000001', studioName: 'Lens & Light',
      distanceKm: 3.94, ratingAverage: 4.5, ratingCount: 2,
    );
    const frame = PhotographerProfile(id: 'p2', username: 'b', phone: '', studioName: 'Frame Co', distanceKm: 0.6);

    Future<void> pump(WidgetTester tester, NearYouSection section) =>
        tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: section))));

    NearYouSection section({
      NearYouStatus status = NearYouStatus.ready,
      List<PhotographerProfile> photographers = const [lens, frame],
      List<String>? log,
    }) =>
        NearYouSection(
          status: status,
          photographers: photographers,
          radiusKm: 25,
          onOpen: (p) => log?.add('open ${p.id}'),
          onCall: (p) => log?.add('call ${p.id}'),
          onChat: (p) => log?.add('chat ${p.id}'),
          onAddLocation: () => log?.add('add location'),
          onRetry: () => log?.add('retry'),
        );

    testWidgets('shows nearby photographers nearest first with distance and rating', (tester) async {
      final log = <String>[];
      await pump(tester, section(log: log));
      expect(find.text('Near you'), findsOneWidget);
      expect(find.text('within 25 km of your studio'), findsOneWidget);
      expect(find.text('Lens & Light'), findsOneWidget);
      expect(find.text('3.9 km away'), findsOneWidget);
      expect(find.text('600 m away'), findsOneWidget);
      expect(find.text('4.5 (2)'), findsOneWidget);
      // Call only for photographers with a phone number; chat for everyone.
      expect(find.text('Call'), findsOneWidget);
      expect(find.text('Chat'), findsNWidgets(2));

      await tester.tap(find.text('Call'));
      await tester.tap(find.text('Chat').last);
      await tester.tap(find.text('Lens & Light'));
      expect(log, ['call p1', 'chat p2', 'open p1']);
    });

    testWidgets('asks for a studio location when the user has none', (tester) async {
      final log = <String>[];
      await pump(tester, section(status: NearYouStatus.needsLocation, log: log));
      expect(find.text('Add your studio location to see photographers near you.'), findsOneWidget);
      await tester.tap(find.text('Add location'));
      expect(log, ['add location']);
    });

    testWidgets('empty, error and loading states', (tester) async {
      await pump(tester, section(photographers: const []));
      expect(find.text('No photographers within 25 km of your studio yet.'), findsOneWidget);

      final log = <String>[];
      await pump(tester, section(status: NearYouStatus.error, log: log));
      await tester.tap(find.text('Retry'));
      expect(log, ['retry']);

      await pump(tester, section(status: NearYouStatus.loading));
      expect(find.text('Near you'), findsOneWidget);
      expect(find.text('Lens & Light'), findsNothing);
    });
  });
}
