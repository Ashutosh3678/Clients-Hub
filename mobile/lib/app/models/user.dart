class User {
  const User({
    required this.id,
    required this.username,
    required this.phone,
    this.studioName = '',
    this.ownerName = '',
    this.email = '',
    this.city = '',
    this.state = '',
    this.district = '',
    this.country = 'India',
    this.address = '',
    this.about = '',
    this.instagram = '',
    this.youtube = '',
    this.website = '',
    this.specialties = '',
    this.categories = const [],
    this.logoUrl = '',
    this.paymentQrUrl = '',
    this.googleId = '',
    this.appleId = '',
    this.needsPasswordSetup = false,
    this.locationVerified = false,
    this.latitude,
    this.longitude,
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
  final String country;
  final String address;
  final String about;
  final String instagram;
  final String youtube;
  final String website;
  final String specialties;
  final List<String> categories;
  final String logoUrl;
  final String paymentQrUrl;
  final String googleId;
  final String appleId;
  final bool needsPasswordSetup;

  /// True when the studio location was picked on Google Maps (server-side
  /// flag, so it holds across devices). Legacy users have it false.
  final bool locationVerified;
  final double? latitude;
  final double? longitude;

  bool get hasCategories => categories.isNotEmpty;

  String get displayStudioName =>
      studioName.isNotEmpty ? studioName : 'Your studio';

  String get displayOwner => ownerName.isNotEmpty ? ownerName : username;

  bool get isGoogleUser => googleId.isNotEmpty;
  bool get isAppleUser => appleId.isNotEmpty;

  /// Whether the user has an exact verified studio location via Google Maps.
  bool get hasVerifiedLocation =>
      latitude != null &&
      longitude != null &&
      latitude != 0.0 &&
      longitude != 0.0 &&
      address.trim().isNotEmpty;

  /// True when basic profile identity fields (name, and phone or email)
  /// are filled. Used to distinguish brand new users needing initial onboarding
  /// from users who have completed their initial profile setup.
  bool get hasBasicProfileFilled =>
      (studioName.trim().isNotEmpty || ownerName.trim().isNotEmpty || username.trim().isNotEmpty) &&
      (phone.trim().isNotEmpty || email.trim().isNotEmpty);

  /// Socials (instagram, youtube, website) and the logo are optional.
  /// Studio Location is mandatory for all users (new and existing).
  bool get isProfileIncomplete =>
      !hasVerifiedLocation ||
      [
        studioName,
        ownerName,
        phone,
        email,
        city,
        address,
        specialties,
        about,
      ].any((value) => value.trim().isEmpty);

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id'] as String? ?? json['_id'] as String? ?? '',
      username: json['username'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      studioName: json['studioName'] as String? ?? '',
      ownerName: json['ownerName'] as String? ?? '',
      email: json['email'] as String? ?? '',
      city: json['city'] as String? ?? '',
      state: json['state'] as String? ?? '',
      district: json['district'] as String? ?? '',
      country: json['country'] as String? ?? 'India',
      address: json['address'] as String? ?? '',
      about: json['about'] as String? ?? '',
      instagram: json['instagram'] as String? ?? '',
      youtube: json['youtube'] as String? ?? '',
      website: json['website'] as String? ?? '',
      specialties: json['specialties'] as String? ?? '',
      categories: (json['categories'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          ((json['specialties'] is String && (json['specialties'] as String).trim().isNotEmpty)
              ? (json['specialties'] as String)
                  .split(',')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList()
              : const []),
      logoUrl: json['logoUrl'] as String? ?? '',
      paymentQrUrl: json['paymentQrUrl'] as String? ?? '',
      googleId: json['googleId'] as String? ?? '',
      appleId: json['appleId'] as String? ?? '',
      needsPasswordSetup: json['needsPasswordSetup'] as bool? ?? false,
      locationVerified: json['locationVerified'] as bool? ?? false,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'username': username,
      'phone': phone,
      'studioName': studioName,
      'ownerName': ownerName,
      'email': email,
      'city': city,
      'state': state,
      'district': district,
      'country': country,
      'address': address,
      'about': about,
      'instagram': instagram,
      'youtube': youtube,
      'website': website,
      'specialties': specialties,
      'categories': categories,
      'logoUrl': logoUrl,
      'paymentQrUrl': paymentQrUrl,
      'googleId': googleId,
      'appleId': appleId,
      'needsPasswordSetup': needsPasswordSetup,
      'locationVerified': locationVerified,
      'latitude': latitude,
      'longitude': longitude,
    };
  }

  User copyWith({
    String? studioName,
    String? ownerName,
    String? phone,
    String? email,
    String? city,
    String? state,
    String? district,
    String? country,
    String? address,
    String? about,
    String? instagram,
    String? youtube,
    String? website,
    String? specialties,
    List<String>? categories,
    String? logoUrl,
    String? paymentQrUrl,
    String? googleId,
    String? appleId,
    bool? needsPasswordSetup,
    bool? locationVerified,
    double? latitude,
    double? longitude,
  }) {
    return User(
      id: id,
      username: username,
      phone: phone ?? this.phone,
      studioName: studioName ?? this.studioName,
      ownerName: ownerName ?? this.ownerName,
      email: email ?? this.email,
      city: city ?? this.city,
      state: state ?? this.state,
      district: district ?? this.district,
      country: country ?? this.country,
      address: address ?? this.address,
      about: about ?? this.about,
      instagram: instagram ?? this.instagram,
      youtube: youtube ?? this.youtube,
      website: website ?? this.website,
      specialties: specialties ?? this.specialties,
      categories: categories ?? this.categories,
      logoUrl: logoUrl ?? this.logoUrl,
      paymentQrUrl: paymentQrUrl ?? this.paymentQrUrl,
      googleId: googleId ?? this.googleId,
      appleId: appleId ?? this.appleId,
      needsPasswordSetup: needsPasswordSetup ?? this.needsPasswordSetup,
      locationVerified: locationVerified ?? this.locationVerified,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
    );
  }
}
