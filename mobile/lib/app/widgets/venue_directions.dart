import 'package:flutter/material.dart';

import '../services/maps_api_service.dart';
import '../theme/app_colors.dart';
import '../utils/geo_distance_utils.dart';
import '../utils/launcher_utils.dart';

/// Distance/drive-time chip plus a "Directions" button for a venue.
///
/// With Google Maps configured on the server it shows real road distance and
/// traffic-aware drive time from [originLatitude]/[originLongitude] (usually
/// the studio). Otherwise it falls back to straight-line distance. The
/// Directions button always works — it opens Google Maps navigation from the
/// user's current position.
class VenueDirections extends StatefulWidget {
  const VenueDirections({
    super.key,
    this.latitude,
    this.longitude,
    this.address,
    this.placeId,
    this.originLatitude,
    this.originLongitude,
    this.originLabel = 'studio',
  });

  final double? latitude;
  final double? longitude;
  final String? address;
  final String? placeId;
  final double? originLatitude;
  final double? originLongitude;
  final String originLabel;

  @override
  State<VenueDirections> createState() => _VenueDirectionsState();
}

class _VenueDirectionsState extends State<VenueDirections> {
  // Shared across screens so revisiting an event doesn't re-bill a route.
  static final Map<String, RouteInfo?> _routeCache = {};

  RouteInfo? _route;

  static bool _valid(double? v) => v != null && !v.isNaN && v != 0;

  bool get _hasVenue => _valid(widget.latitude) && _valid(widget.longitude);
  bool get _hasOrigin =>
      _valid(widget.originLatitude) && _valid(widget.originLongitude);

  String get _cacheKey =>
      '${widget.originLatitude},${widget.originLongitude}->${widget.latitude},${widget.longitude}';

  @override
  void initState() {
    super.initState();
    _loadRoute();
  }

  @override
  void didUpdateWidget(covariant VenueDirections old) {
    super.didUpdateWidget(old);
    if (old.latitude != widget.latitude ||
        old.longitude != widget.longitude ||
        old.originLatitude != widget.originLatitude ||
        old.originLongitude != widget.originLongitude) {
      _route = null;
      _loadRoute();
    }
  }

  Future<void> _loadRoute() async {
    if (!_hasVenue || !_hasOrigin || !MapsApiService.instance.isAvailable) {
      return;
    }
    final key = _cacheKey;
    if (_routeCache.containsKey(key)) {
      setState(() => _route = _routeCache[key]);
      return;
    }
    final route = await MapsApiService.instance.route(
      originLatitude: widget.originLatitude!,
      originLongitude: widget.originLongitude!,
      destinationLatitude: widget.latitude!,
      destinationLongitude: widget.longitude!,
    );
    _routeCache[key] = route;
    if (mounted && key == _cacheKey) setState(() => _route = route);
  }

  String? get _distanceText {
    final route = _route;
    if (route != null) {
      return '${route.distanceLabel} · ${route.durationLabel} drive from ${widget.originLabel}';
    }
    if (!_hasVenue || !_hasOrigin) return null;
    final km = GeoDistanceUtils.calculateHaversineKm(
      widget.originLatitude!,
      widget.originLongitude!,
      widget.latitude!,
      widget.longitude!,
    );
    if (km < 0.05) return 'At ${widget.originLabel}';
    return km < 1
        ? '${(km * 1000).round()} m from ${widget.originLabel}'
        : '${km.toStringAsFixed(1)} km from ${widget.originLabel}';
  }

  double? get _km {
    if (_route != null) return _route!.distanceMeters / 1000;
    if (!_hasVenue || !_hasOrigin) return null;
    return GeoDistanceUtils.calculateHaversineKm(
      widget.originLatitude!,
      widget.originLongitude!,
      widget.latitude!,
      widget.longitude!,
    );
  }

  @override
  Widget build(BuildContext context) {
    final canNavigate =
        _hasVenue || (widget.address?.trim().isNotEmpty ?? false);
    final text = _distanceText;
    final color = (_km ?? 0) < 25 ? AppColors.pastelMint : AppColors.sky;

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (text != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: color.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_route != null) ...[
                  Icon(Icons.directions_car_rounded, size: 12, color: color),
                  const SizedBox(width: 4),
                ],
                Text(
                  text,
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        if (canNavigate)
          InkWell(
            key: const ValueKey('venue_directions_button'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => LauncherUtils.openDirections(
              context,
              latitude: widget.latitude,
              longitude: widget.longitude,
              placeId: widget.placeId,
              address: widget.address,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.sky.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.sky.withValues(alpha: 0.4)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.directions_rounded,
                    size: 14,
                    color: AppColors.sky,
                  ),
                  SizedBox(width: 4),
                  Text(
                    'Directions',
                    style: TextStyle(
                      color: AppColors.sky,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
