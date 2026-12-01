import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../utils/google_maps_location_parser.dart';
import 'api_config.dart';
import 'location_search_service.dart';

/// One row in the venue search dropdown.
///
/// Google suggestions only carry a [placeId]; coordinates are fetched with
/// [MapsApiService.placeDetails] when the user picks one (that is how Google
/// bills autocomplete sessions). OpenStreetMap fallback suggestions come with
/// a ready [place].
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.primaryText,
    required this.secondaryText,
    this.placeId,
    this.distanceMeters,
    this.place,
  });

  final String? placeId;
  final String primaryText;
  final String secondaryText;
  final int? distanceMeters;
  final PlaceLocation? place;

  factory PlaceSuggestion.fromJson(Map<String, dynamic> json) {
    final place = json['place'];
    return PlaceSuggestion(
      placeId: json['placeId'] as String?,
      primaryText: json['primaryText'] as String? ?? '',
      secondaryText: json['secondaryText'] as String? ?? '',
      distanceMeters: (json['distanceMeters'] as num?)?.round(),
      place: place is Map<String, dynamic>
          ? PlaceLocation.fromApi(place)
          : null,
    );
  }
}

/// Real road distance and travel time between two points.
class RouteInfo {
  const RouteInfo({
    required this.distanceMeters,
    required this.durationSeconds,
  });

  final int distanceMeters;
  final int durationSeconds;

  String get distanceLabel => distanceMeters >= 1000
      ? '${(distanceMeters / 1000).toStringAsFixed(distanceMeters >= 100000 ? 0 : 1)} km'
      : '$distanceMeters m';

  String get durationLabel {
    final minutes = (durationSeconds / 60).round();
    if (minutes < 60) return '$minutes min';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h h' : '$h h $m min';
  }
}

/// Client for the app's /api/maps endpoints. The server holds the Google
/// Maps key and falls back to OpenStreetMap when no key is configured.
///
/// All methods return null / empty instead of throwing, so callers can fall
/// back to their previous behaviour when offline or signed out.
class MapsApiService {
  MapsApiService({http.Client? client}) : _client = client ?? http.Client();

  /// Shared client. Not final so widget tests can swap in a mock-backed one.
  static MapsApiService instance = MapsApiService();

  /// Kept in sync with the signed-in session by AuthProvider.
  static String? authToken;

  final http.Client _client;
  static const _timeout = Duration(seconds: 8);

  bool get isAvailable => (authToken ?? '').isNotEmpty;

  /// Random token grouping one search (keystrokes + the final selection) so
  /// Google bills it as a single autocomplete session.
  static String newSessionToken() {
    final rng = Random.secure();
    return List.generate(32, (_) => rng.nextInt(16).toRadixString(16)).join();
  }

  Future<Map<String, dynamic>?> _get(
    String path,
    Map<String, String?> query,
  ) async {
    final token = authToken;
    if (token == null || token.isEmpty) return null;
    final params = <String, String>{
      for (final e in query.entries)
        if (e.value != null && e.value!.isNotEmpty) e.key: e.value!,
    };
    final uri = Uri.parse(
      '${ApiConfig.baseUrl}/maps$path',
    ).replace(queryParameters: params.isEmpty ? null : params);
    try {
      final res = await _client
          .get(
            uri,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      // Always UTF-8: place names contain characters like "–" or "é", and
      // res.body would fall back to Latin-1 if the charset header is missing.
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      return body is Map<String, dynamic> ? body : null;
    } catch (_) {
      return null;
    }
  }

  static String? _num(double? v) =>
      v == null || v.isNaN || v.isInfinite ? null : v.toString();

  Future<List<PlaceSuggestion>> autocomplete(
    String query, {
    String? sessionToken,
    double? latitude,
    double? longitude,
  }) async {
    if (query.trim().length < 2) return const [];
    final body = await _get('/autocomplete', {
      'q': query.trim(),
      'sessionToken': sessionToken,
      'lat': _num(latitude),
      'lng': _num(longitude),
    });
    final list = body?['suggestions'];
    if (list is! List) return const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(PlaceSuggestion.fromJson)
        .where((s) => s.primaryText.isNotEmpty)
        .toList();
  }

  Future<PlaceLocation?> placeDetails(
    String placeId, {
    String? sessionToken,
  }) async {
    final body = await _get('/place/${Uri.encodeComponent(placeId)}', {
      'sessionToken': sessionToken,
    });
    final place = body?['place'];
    return place is Map<String, dynamic> ? PlaceLocation.fromApi(place) : null;
  }

  /// Turns a picked suggestion into a full place (coordinates included).
  Future<PlaceLocation?> resolve(
    PlaceSuggestion s, {
    String? sessionToken,
  }) async {
    if (s.place != null) return s.place;
    final id = s.placeId;
    if (id == null || id.isEmpty) return null;
    return placeDetails(id, sessionToken: sessionToken);
  }

  Future<PlaceLocation?> geocode(
    String query, {
    double? latitude,
    double? longitude,
  }) async {
    if (query.trim().isEmpty) return null;
    final body = await _get('/geocode', {
      'q': query.trim(),
      'lat': _num(latitude),
      'lng': _num(longitude),
    });
    final place = body?['place'];
    return place is Map<String, dynamic> ? PlaceLocation.fromApi(place) : null;
  }

  Future<ReverseGeocodeResult?> reverseGeocode(
    double latitude,
    double longitude,
  ) async {
    final body = await _get('/reverse', {
      'lat': latitude.toString(),
      'lng': longitude.toString(),
    });
    final place = body?['place'];
    if (place is! Map<String, dynamic>) return null;
    String? str(String key) {
      final v = place[key]?.toString().trim() ?? '';
      return v.isEmpty ? null : v;
    }

    return ReverseGeocodeResult(
      displayName:
          str('formattedAddress') ?? str('name') ?? '$latitude, $longitude',
      city: str('city'),
      state: str('state'),
      district: str('district'),
      country: str('country'),
      countryCode: str('countryCode'),
    );
  }

  /// Road distance + traffic-aware drive time. Null when unavailable
  /// (no Google key on the server, offline, or no route).
  Future<RouteInfo?> route({
    required double originLatitude,
    required double originLongitude,
    required double destinationLatitude,
    required double destinationLongitude,
  }) async {
    final body = await _get('/route', {
      'originLat': _num(originLatitude),
      'originLng': _num(originLongitude),
      'destLat': _num(destinationLatitude),
      'destLng': _num(destinationLongitude),
      'mode': 'drive',
    });
    final r = body?['route'];
    if (r is! Map<String, dynamic>) return null;
    final meters = (r['distanceMeters'] as num?)?.round() ?? 0;
    final seconds = (r['durationSeconds'] as num?)?.round() ?? 0;
    if (meters <= 0 && seconds <= 0) return null;
    return RouteInfo(distanceMeters: meters, durationSeconds: seconds);
  }
}
