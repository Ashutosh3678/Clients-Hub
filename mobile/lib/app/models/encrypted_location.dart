/// Phase 4L — Encrypted Location Model.
///
/// Encapsulates geographic coordinates shared securely inside an E2EE message envelope:
/// - [latitude] and [longitude] within standard GPS ranges (-90..90, -180..180).
/// - [timestamp] when location was acquired/shared.
/// - Optional [label] (e.g. "Meeting Point", "Studio Entrance").
/// - Optional [accuracy] in meters.
///
/// Security Invariants:
/// - Coordinates are transmitted ONLY inside the end-to-end encrypted Olm/Megolm
///   message payload. The backend relay NEVER sees plaintext coordinates.
/// - No background tracking or continuous history retention.
class EncryptedLocation {
  const EncryptedLocation({
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.label,
    this.accuracy,
  });

  /// Latitude in degrees (-90.0 to 90.0).
  final double latitude;

  /// Longitude in degrees (-180.0 to 180.0).
  final double longitude;

  /// Time when the coordinates were recorded or sent.
  final DateTime timestamp;

  /// Optional human-readable place description or name.
  final String? label;

  /// Horizontal accuracy in meters, if provided by the device GPS.
  final double? accuracy;

  /// Validates whether the coordinates fall within legal Earth GPS ranges.
  bool get isValid =>
      latitude >= -90.0 &&
      latitude <= 90.0 &&
      longitude >= -180.0 &&
      longitude <= 180.0;

  /// Formatted coordinates string (e.g., "37.7749°, -122.4194°").
  String get formattedCoordinates {
    final latSign = latitude >= 0 ? 'N' : 'S';
    final lonSign = longitude >= 0 ? 'E' : 'W';
    return '${latitude.abs().toStringAsFixed(4)}° $latSign, ${longitude.abs().toStringAsFixed(4)}° $lonSign';
  }

  /// Generates a standard geo URI for map apps (`geo:lat,lng?q=lat,lng(label)`).
  Uri toGeoUri() {
    final encodedLabel = Uri.encodeComponent(label ?? 'Shared Location');
    return Uri.parse('geo:$latitude,$longitude?q=$latitude,$longitude($encodedLabel)');
  }

  /// Generates an external web map URL fallback (Google Maps).
  Uri toMapWebUri() {
    return Uri.parse('https://www.google.com/maps/search/?api=1&query=$latitude,$longitude');
  }

  /// Generates an OpenStreetMap URL fallback.
  Uri toOpenStreetMapUri() {
    return Uri.parse('https://www.openstreetmap.org/?mlat=$latitude&mlon=$longitude#map=16/$latitude/$longitude');
  }

  EncryptedLocation copyWith({
    double? latitude,
    double? longitude,
    DateTime? timestamp,
    String? label,
    double? accuracy,
  }) {
    return EncryptedLocation(
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      timestamp: timestamp ?? this.timestamp,
      label: label ?? this.label,
      accuracy: accuracy ?? this.accuracy,
    );
  }

  Map<String, dynamic> toJson() => {
        'latitude': latitude,
        'longitude': longitude,
        'timestamp': timestamp.toUtc().toIso8601String(),
        if (label != null && label!.isNotEmpty) 'label': label,
        if (accuracy != null) 'accuracy': accuracy,
      };

  factory EncryptedLocation.fromJson(Map<String, dynamic> json) {
    final lat = (json['latitude'] as num?)?.toDouble() ?? 0.0;
    final lng = (json['longitude'] as num?)?.toDouble() ?? 0.0;
    final timeStr = json['timestamp'] as String?;
    final time = timeStr != null
        ? DateTime.tryParse(timeStr)?.toUtc() ?? DateTime.now().toUtc()
        : DateTime.now().toUtc();

    return EncryptedLocation(
      latitude: lat,
      longitude: lng,
      timestamp: time,
      label: json['label'] as String?,
      accuracy: (json['accuracy'] as num?)?.toDouble(),
    );
  }
}
