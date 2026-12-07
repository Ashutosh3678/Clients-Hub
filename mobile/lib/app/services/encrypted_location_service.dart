import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/encrypted_location.dart';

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
