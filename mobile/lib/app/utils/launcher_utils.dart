import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_snackbar.dart';

class LauncherUtils {
  const LauncherUtils._();

  /// Launch the native dialer app with [phoneNumber].
  static Future<bool> makePhoneCall(BuildContext context, String phoneNumber) async {
    final clean = phoneNumber.replaceAll(RegExp(r'[^\d+]'), '');
    if (clean.isEmpty) {
      _showFeedback(context, 'No phone number provided');
      return false;
    }

    HapticFeedback.lightImpact();
    final uri = Uri.parse('tel:$clean');
    try {
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri);
      } else {
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      if (context.mounted) {
        _showFeedback(context, 'Could not open dialer for $phoneNumber');
      }
      return false;
    }
  }

  /// Launch native email client with [emailAddress].
  static Future<bool> sendEmail(BuildContext context, String emailAddress) async {
    final clean = emailAddress.trim();
    if (clean.isEmpty) {
      _showFeedback(context, 'No email address provided');
      return false;
    }

    HapticFeedback.lightImpact();
    final uri = Uri.parse('mailto:$clean');
    try {
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri);
      } else {
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      if (context.mounted) {
        _showFeedback(context, 'Could not open email app for $clean');
      }
      return false;
    }
  }

  /// Launch WhatsApp with [phoneNumber] and optional [prefilledMessage].
  static Future<bool> openWhatsApp(
    BuildContext context,
    String phoneNumber, {
    String? prefilledMessage,
  }) async {
    final cleanDigits = phoneNumber.replaceAll(RegExp(r'\D'), '');
    if (cleanDigits.isEmpty) {
      _showFeedback(context, 'No phone number provided');
      return false;
    }
    final normalized =
        cleanDigits.length == 10 ? '91$cleanDigits' : cleanDigits;
    final textParam =
        prefilledMessage != null ? Uri.encodeComponent(prefilledMessage) : '';
    final urlString =
        'https://wa.me/$normalized${textParam.isNotEmpty ? '?text=$textParam' : ''}';
    final uri = Uri.parse(urlString);

    HapticFeedback.lightImpact();
    try {
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        return await launchUrl(uri);
      }
    } catch (_) {
      if (context.mounted) {
        _showFeedback(context, 'Could not open WhatsApp for $phoneNumber');
      }
      return false;
    }
  }

  /// Google Maps directions URL (no API key needed). Prefers exact
  /// coordinates, then a Google place ID, then the address text.
  static Uri? directionsUri({
    double? latitude,
    double? longitude,
    String? placeId,
    String? address,
  }) {
    final hasCoords = latitude != null &&
        longitude != null &&
        !latitude.isNaN &&
        !longitude.isNaN &&
        !(latitude == 0 && longitude == 0);
    final text = address?.trim() ?? '';
    if (!hasCoords && text.isEmpty) return null;
    return Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': hasCoords ? '$latitude,$longitude' : text,
      if (placeId != null && placeId.isNotEmpty) 'destination_place_id': placeId,
      'travelmode': 'driving',
    });
  }

  /// Opens turn-by-turn directions to a venue in Google Maps — the app when
  /// installed, otherwise Google Maps in the browser. The start point is the
  /// user's current location.
  static Future<bool> openDirections(
    BuildContext context, {
    double? latitude,
    double? longitude,
    String? placeId,
    String? address,
  }) async {
    final webUri = directionsUri(
      latitude: latitude,
      longitude: longitude,
      placeId: placeId,
      address: address,
    );
    if (webUri == null) {
      _showFeedback(context, 'No location saved for directions');
      return false;
    }
    HapticFeedback.lightImpact();

    // iOS: the Google Maps app has its own scheme; the https link would open
    // Safari instead. Android hands the https link to the Maps app itself.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final appUri = Uri.parse(
        'comgooglemaps://?daddr=${Uri.encodeComponent(webUri.queryParameters['destination']!)}&directionsmode=driving',
      );
      try {
        if (await launchUrl(appUri, mode: LaunchMode.externalApplication)) {
          return true;
        }
      } catch (_) {
        // Google Maps app not installed — fall through to the web link.
      }
    }

    try {
      if (await launchUrl(webUri, mode: LaunchMode.externalApplication)) {
        return true;
      }
      return await launchUrl(webUri);
    } catch (_) {
      if (context.mounted) _showFeedback(context, 'Could not open Google Maps');
      return false;
    }
  }

  static void _showFeedback(BuildContext context, String message) {
    AppSnackBar.error(context, message);
  }
}
