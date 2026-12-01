import 'package:flutter/foundation.dart';

@immutable
class PhotographerProfile {
  const PhotographerProfile({
    required this.id,
    required this.username,
    required this.phone,
    this.studioName = '',
    this.ownerName = '',
    this.email = '',
    this.city = '',
    this.state = '',
    this.district = '',
    this.address = '',
    this.about = '',
    this.instagram = '',
    this.website = '',
    this.categories = const [],
    this.specialties = '',
    this.logoUrl = '',
    this.latitude,
    this.longitude,
    this.distanceKm,
    this.ratingAverage = 0,
    this.ratingCount = 0,
  });

  final String id;
  final String username;
  final String phone;
  final String studioName;
  final String ownerName;
  final String email;
  final String city;
  final String state;
  final String district;
  final String address;
  final String about;
  final String instagram;
  final String website;
  final List<String> categories;
  final String specialties;
  final String logoUrl;
  final double? latitude;
  final double? longitude;
  final double? distanceKm;

  /// Average of other photographers' star ratings (0 when unrated).
  final double ratingAverage;
  final int ratingCount;

  bool get hasRatings => ratingCount > 0;

  /// Same profile with a refreshed rating (after someone rates them).
  PhotographerProfile withRating({
    required double average,
    required int count,
  }) => PhotographerProfile(
    id: id,
    username: username,
    phone: phone,
    studioName: studioName,
    ownerName: ownerName,
    email: email,
    city: city,
    state: state,
    district: district,
    address: address,
    about: about,
    instagram: instagram,
    website: website,
    categories: categories,
    specialties: specialties,
    logoUrl: logoUrl,
    latitude: latitude,
    longitude: longitude,
    distanceKm: distanceKm,
    ratingAverage: average,
    ratingCount: count,
  );

  String? get displayDistance {
    if (distanceKm == null) return null;
    return '${distanceKm!.toStringAsFixed(1)} km away';
  }

  String get displayName => studioName.trim().isNotEmpty
      ? studioName
      : (ownerName.trim().isNotEmpty ? ownerName : username);

  String get displayOwner => ownerName.trim().isNotEmpty ? ownerName : username;

  String get displayLocation {
    final area = district.trim().isNotEmpty ? district : city;
    if (state.trim().isNotEmpty && area.trim().isNotEmpty) {
      return '$area • $state';
    }
    if (city.trim().isNotEmpty && address.trim().isNotEmpty) {
      return '$city • $address';
    }
    if (city.trim().isNotEmpty) return city;
    if (address.trim().isNotEmpty) return address;
    return 'Location not specified';
  }

  factory PhotographerProfile.fromJson(Map<String, dynamic> json) {
    return PhotographerProfile(
      id: json['id'] as String? ?? json['_id'] as String? ?? '',
      username: json['username'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      studioName: json['studioName'] as String? ?? '',
      ownerName: json['ownerName'] as String? ?? '',
      email: json['email'] as String? ?? '',
      city: json['city'] as String? ?? '',
      state: json['state'] as String? ?? '',
      district: json['district'] as String? ?? '',
      address: json['address'] as String? ?? '',
      about: json['about'] as String? ?? '',
      instagram: json['instagram'] as String? ?? '',
      website: json['website'] as String? ?? '',
      categories:
          (json['categories'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          ((json['specialties'] is String &&
                  (json['specialties'] as String).trim().isNotEmpty)
              ? (json['specialties'] as String)
                    .split(',')
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList()
              : const []),
      specialties: json['specialties'] as String? ?? '',
      logoUrl: json['logoUrl'] as String? ?? '',
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      distanceKm: (json['distanceKm'] as num?)?.toDouble(),
      ratingAverage: (json['ratingAverage'] as num?)?.toDouble() ?? 0,
      ratingCount: (json['ratingCount'] as num?)?.round() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'phone': phone,
    'studioName': studioName,
    'ownerName': ownerName,
    'email': email,
    'city': city,
    'state': state,
    'district': district,
    'address': address,
    'about': about,
    'instagram': instagram,
    'website': website,
    'categories': categories,
    'specialties': specialties,
    'logoUrl': logoUrl,
    'latitude': latitude,
    'longitude': longitude,
    'distanceKm': distanceKm,
    'ratingAverage': ratingAverage,
    'ratingCount': ratingCount,
  };
}
