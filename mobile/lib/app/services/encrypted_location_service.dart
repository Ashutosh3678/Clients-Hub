import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../models/encrypted_location.dart';
import 'api_config.dart';

class ChatPlaceSuggestion {
  const ChatPlaceSuggestion({
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
  });

  final String name;
  final String address;
  final double latitude;
  final double longitude;
}

/// Exceptions for location operations.
class LocationPermissionDeniedException implements Exception {
  const LocationPermissionDeniedException([this.message = 'Location permission was denied.']);
  final String message;
  @override
  String toString() => message;
}

class LocationPermissionPermanentlyDeniedException implements Exception {
  const LocationPermissionPermanentlyDeniedException([
    this.message = 'Location permission is permanently denied. Please enable it in device settings.',
  ]);
  final String message;
  @override
  String toString() => message;
}

class LocationServiceDisabledException implements Exception {
  const LocationServiceDisabledException([
    this.message = 'Location services are disabled on the device. Please turn on GPS.',
  ]);
  final String message;
  @override
  String toString() => message;
}

/// Phase 4L — Encrypted Location Service.
///
/// Responsibilities:
/// - Checks and requests device location permissions strictly on-demand.
/// - Retrieves current GPS coordinates safely without continuous background tracking.
/// - Validates coordinate sanity (-90..90, -180..180).
/// - Provides helper to open coordinates in external navigation or map applications via [url_launcher].
class EncryptedLocationService {
  EncryptedLocationService();

  static final EncryptedLocationService instance = EncryptedLocationService();

  /// Requests permission (if needed) and fetches the current device location.
  ///
  /// Guarantees:
  /// - Only queries GPS when explicitly invoked by user action.
  /// - Times out after [timeLimit] (defaults to 15s) to avoid hanging.
  Future<EncryptedLocation> getCurrentLocation({
    String? label,
    Duration timeLimit = const Duration(seconds: 15),
  }) async {
    // 1. Check if location services are enabled
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw const LocationServiceDisabledException();
    }

    // 2. Check and request permissions
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        throw const LocationPermissionDeniedException();
      }
    }

    if (permission == LocationPermission.deniedForever) {
      throw const LocationPermissionPermanentlyDeniedException();
    }

    // 3. Acquire current location (balanced accuracy resolves fast indoors;
    //    fall back to last known or low accuracy if GPS fix times out).
    Position? position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
    } catch (_) {
      position = await Geolocator.getLastKnownPosition();
      position ??= await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: Duration(seconds: 8),
        ),
      );
    }

    // 4. Validate coordinates
    if (position.latitude < -90.0 ||
        position.latitude > 90.0 ||
        position.longitude < -180.0 ||
        position.longitude > 180.0) {
      throw StateError('Invalid GPS coordinates acquired: ${position.latitude}, ${position.longitude}');
    }

    return EncryptedLocation(
      latitude: position.latitude,
      longitude: position.longitude,
      timestamp: position.timestamp,
      label: label,
      accuracy: position.accuracy,
    );
  }

  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  /// Searches places using the backend Google Maps Places API proxy.
  Future<List<ChatPlaceSuggestion>> searchPlaces(
    String query, {
    required String token,
    double? latitude,
    double? longitude,
  }) async {
    final clean = query.trim();
    if (clean.length < 2) return [];
    final params = <String, String>{'q': clean};
    if (latitude != null && longitude != null) {
      params['lat'] = latitude.toString();
      params['lng'] = longitude.toString();
    }
    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/places/search')
        .replace(queryParameters: params);
    final res = await http
        .get(
          uri,
          headers: {
            if (token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return [];
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final list = body['places'] as List<dynamic>? ?? [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(
          (item) => ChatPlaceSuggestion(
            name: item['name'] as String? ?? 'Location',
            address: item['address'] as String? ?? '',
            latitude: (item['latitude'] as num?)?.toDouble() ?? 0,
            longitude: (item['longitude'] as num?)?.toDouble() ?? 0,
          ),
        )
        .where((p) => p.latitude != 0 && p.longitude != 0)
        .toList();
  }

  /// Resolves coordinates to a readable street/area address via Google Maps Geocoding API.
  Future<String?> reverseGeocode(
    double latitude,
    double longitude, {
    required String token,
  }) async {
    try {
      final uri = Uri.parse('${ApiConfig.baseUrl}/chat/places/reverse').replace(
        queryParameters: {
          'lat': latitude.toString(),
          'lng': longitude.toString(),
        },
      );
      final res = await http
          .get(
            uri,
            headers: {
              if (token.isNotEmpty) 'Authorization': 'Bearer $token',
            },
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        final addr = body['address'] as String?;
        if (addr != null && addr.trim().isNotEmpty) return addr.trim();
      }
    } catch (_) {}
    return null;
  }

  /// Opens the shared location in the user's default map app (Apple Maps / Google Maps),
  /// falling back to OpenStreetMap / web Google Maps if geo URI cannot be launched.
  Future<bool> openLocationInMaps(EncryptedLocation location) async {
    // 1. Google Maps app on iOS (the https link below would open Safari).
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final appUri = Uri.parse(
        'comgooglemaps://?q=${location.latitude},${location.longitude}&center=${location.latitude},${location.longitude}&zoom=16',
      );
      try {
        if (await launchUrl(appUri, mode: LaunchMode.externalApplication)) {
          return true;
        }
      } catch (_) {
        // Google Maps app not installed.
      }
    }

    // 2. Google Maps link — Android hands it to the Google Maps app;
    //    elsewhere it opens Google Maps in the browser.
    final webUri = location.toMapWebUri();
    try {
      if (await launchUrl(webUri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } catch (e) {
      debugPrint('[EncryptedLocationService] web maps URI launch failed: $e');
    }

    // 3. Any installed maps app via geo: URI
    final geoUri = location.toGeoUri();
    try {
      if (await canLaunchUrl(geoUri)) {
        return await launchUrl(geoUri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('[EncryptedLocationService] geo: URI launch failed: $e');
    }

    // 3. Try OpenStreetMap fallback
    final osmUri = location.toOpenStreetMapUri();
    try {
      if (await canLaunchUrl(osmUri)) {
        return await launchUrl(osmUri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('[EncryptedLocationService] OSM launch failed: $e');
    }

    return false;
  }
}
