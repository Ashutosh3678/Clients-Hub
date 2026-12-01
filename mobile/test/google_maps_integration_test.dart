import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lumen_studio/app/services/location_search_service.dart';
import 'package:lumen_studio/app/services/maps_api_service.dart';
import 'package:lumen_studio/app/utils/launcher_utils.dart';
import 'package:lumen_studio/app/widgets/location_search_field.dart';

/// Fake /api/maps backend. Records every request.
MockClient fakeMapsBackend(List<Uri> calls) => MockClient((request) async {
  calls.add(request.url);
  expect(request.headers['Authorization'], 'Bearer test-token');
  final path = request.url.path;
  Map<String, dynamic> body;
  if (path.endsWith('/maps/autocomplete')) {
    body = {
      'success': true,
      'provider': 'google',
      'suggestions': [
        {
          'placeId': 'ChIJ_vintage_palace_123',
          'primaryText': 'The Vintage Palace',
          'secondaryText': 'Miyapur, Hyderabad, Telangana',
          'distanceMeters': 4200,
        },
      ],
    };
  } else if (path.contains('/maps/place/')) {
    body = {
      'success': true,
      'place': {
        'placeId': 'ChIJ_vintage_palace_123',
        'name': 'The Vintage Palace',
        'formattedAddress': 'Miyapur, Hyderabad, Telangana 500049, India',
        'latitude': 17.4965,
        'longitude': 78.3563,
        'city': 'Hyderabad',
        'district': 'Medchal–Malkajgiri',
        'state': 'Telangana',
        'country': 'India',
      },
    };
  } else if (path.endsWith('/maps/route')) {
    body = {
      'success': true,
      'route': {
        'distanceMeters': 18450,
        'durationSeconds': 2310,
        'mode': 'drive',
      },
    };
  } else if (path.endsWith('/maps/reverse')) {
    body = {
      'success': true,
      'place': {
        'formattedAddress': '12 Road No 36, Jubilee Hills, Hyderabad',
        'city': 'Hyderabad',
        'state': 'Telangana',
        'country': 'India',
        'countryCode': 'in',
      },
    };
  } else {
    return http.Response('{}', 404);
  }
  // Deliberately no charset header: the client must still decode UTF-8.
  return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
});

void main() {
  late List<Uri> calls;

  setUp(() {
    calls = [];
    MapsApiService.authToken = 'test-token';
    MapsApiService.instance = MapsApiService(client: fakeMapsBackend(calls));
  });

  tearDown(() {
    MapsApiService.authToken = null;
    MapsApiService.instance = MapsApiService();
  });

  group('MapsApiService', () {
    test('does nothing while signed out', () async {
      MapsApiService.authToken = null;
      expect(await MapsApiService.instance.autocomplete('palace'), isEmpty);
      expect(calls, isEmpty);
    });

    test('autocomplete passes the session token and location bias', () async {
      final results = await MapsApiService.instance.autocomplete(
        'vintage',
        sessionToken: 'sess12345678',
        latitude: 17.49,
        longitude: 78.35,
      );
      expect(results.single.placeId, 'ChIJ_vintage_palace_123');
      expect(results.single.distanceMeters, 4200);
      expect(calls.single.queryParameters['sessionToken'], 'sess12345678');
      expect(calls.single.queryParameters['lat'], '17.49');
    });

    test(
      'place details become a PlaceLocation with coordinates and place ID',
      () async {
        final place = await MapsApiService.instance.placeDetails(
          'ChIJ_vintage_palace_123',
        );
        expect(place!.latitude, 17.4965);
        expect(place.placeId, 'ChIJ_vintage_palace_123');
        expect(
          place.displayName,
          'The Vintage Palace, Miyapur, Hyderabad, Telangana 500049, India',
        );
        expect(place.state, 'Telangana');
      },
    );

    test('route info formats distance and drive time', () async {
      final route = await MapsApiService.instance.route(
        originLatitude: 17.44,
        originLongitude: 78.39,
        destinationLatitude: 17.33,
        destinationLongitude: 78.46,
      );
      expect(route!.distanceLabel, '18.4 km');
      expect(route.durationLabel, '39 min');
      expect(
        const RouteInfo(
          distanceMeters: 640,
          durationSeconds: 5400,
        ).durationLabel,
        '1 h 30 min',
      );
      expect(
        const RouteInfo(distanceMeters: 640, durationSeconds: 60).distanceLabel,
        '640 m',
      );
    });

    test('reverse geocode returns structured address', () async {
      final r = await MapsApiService.instance.reverseGeocode(17.43, 78.40);
      expect(r!.displayName, '12 Road No 36, Jubilee Hills, Hyderabad');
      expect(r.countryCode, 'in');
    });

    test('session tokens are unique and server-valid', () {
      final a = MapsApiService.newSessionToken();
      final b = MapsApiService.newSessionToken();
      expect(a, isNot(b));
      expect(RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(a), isTrue);
    });
  });

  group('Directions links', () {
    test('use exact coordinates and the Google place ID', () {
      final uri = LauncherUtils.directionsUri(
        latitude: 17.4965,
        longitude: 78.3563,
        placeId: 'ChIJ_vintage_palace_123',
      )!;
      expect(uri.host, 'www.google.com');
      expect(uri.path, '/maps/dir/');
      expect(uri.queryParameters['api'], '1');
      expect(uri.queryParameters['destination'], '17.4965,78.3563');
      expect(
        uri.queryParameters['destination_place_id'],
        'ChIJ_vintage_palace_123',
      );
      expect(uri.queryParameters['travelmode'], 'driving');
    });

    test('fall back to the address text when there are no coordinates', () {
      final uri = LauncherUtils.directionsUri(
        address: 'Taj Falaknuma Palace, Hyderabad',
      )!;
      expect(
        uri.queryParameters['destination'],
        'Taj Falaknuma Palace, Hyderabad',
      );
    });

    test('are unavailable with nothing to navigate to', () {
      expect(LauncherUtils.directionsUri(latitude: 0, longitude: 0), isNull);
      expect(LauncherUtils.directionsUri(address: '  '), isNull);
    });
  });

  testWidgets(
    'location field: Google search suggests venues and locks the picked one',
    (tester) async {
      GoogleFonts.config.allowRuntimeFetching = false;
      final controller = TextEditingController();
      PlaceLocation? selected;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LocationSearchField(
                label: 'Location / Venue',
                controller: controller,
                onLocationSelected: (p) => selected = p,
              ),
            ),
          ),
        ),
      );

      final search = find.byKey(const ValueKey('google_place_search_field'));
      expect(search, findsOneWidget);

      await tester.enterText(search, 'vintage');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      expect(find.text('The Vintage Palace'), findsOneWidget);
      expect(find.text('Powered by Google'), findsOneWidget);
      expect(find.text('4.2 km'), findsOneWidget);

      await tester.tap(find.text('The Vintage Palace'));
      await tester.pumpAndSettle();

      expect(selected?.placeId, 'ChIJ_vintage_palace_123');
      expect(selected?.latitude, 17.4965);
      expect(find.text('Venue Location Verified'), findsOneWidget);
      // The same session token was used for the search and the selection.
      final autocompleteToken = calls
          .firstWhere((u) => u.path.endsWith('/autocomplete'))
          .queryParameters['sessionToken'];
      final detailsToken = calls
          .firstWhere((u) => u.path.contains('/place/'))
          .queryParameters['sessionToken'];
      expect(detailsToken, autocompleteToken);
    },
  );

  testWidgets('location field has no link steps; a pasted link still locks the pin', (
    tester,
  ) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    PlaceLocation? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LocationSearchField(
              label: 'Location / Venue',
              controller: TextEditingController(),
              onLocationSelected: (p) => selected = p,
            ),
          ),
        ),
      ),
    );

    // The old "STEP 1 / STEP 2 – open Google Maps & paste a link" flow is gone.
    expect(find.text('STEP 1'), findsNothing);
    expect(find.text('STEP 2'), findsNothing);
    expect(find.text('Paste Google Maps Link'), findsNothing);
    expect(find.text('Open Google Maps App'), findsNothing);
    expect(find.text('or share a Google Maps link'), findsNothing);

    // Pasting coordinates/link into the search box still resolves the pin.
    final search = find.byKey(const ValueKey('google_place_search_field'));
    await tester.enterText(search, '17.4301, 78.4012');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(selected?.latitude, 17.4301);
    expect(selected?.longitude, 78.4012);
    expect(selected?.displayName, '12 Road No 36, Jubilee Hills, Hyderabad');
  });
}
