// Phase 4P: Location-Based Photographer Request Models.

class RequestLocation {
  const RequestLocation({
    required this.name,
    required this.displayName,
    required this.latitude,
    required this.longitude,
    this.placeId = '',
    this.city,
    this.district,
    this.state,
    this.country = 'India',
  });

  final String placeId;
  final String name;
  final String displayName;
  final double latitude;
  final double longitude;
  final String? city;
  final String? district;
  final String? state;
  final String? country;

  Map<String, dynamic> toJson() => {
        'placeId': placeId,
        'name': name,
        'displayName': displayName,
        'latitude': latitude,
        'longitude': longitude,
        if (city != null) 'city': city,
        if (district != null) 'district': district,
        if (state != null) 'state': state,
        if (country != null) 'country': country,
      };

  factory RequestLocation.fromJson(Map<String, dynamic> json) {
    return RequestLocation(
      placeId: json['placeId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      displayName: json['displayName'] as String? ?? json['name'] as String? ?? '',
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0.0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0.0,
      city: json['city'] as String?,
      district: json['district'] as String?,
      state: json['state'] as String?,
      country: json['country'] as String? ?? 'India',
    );
  }
}

class MatchingPhotographer {
  const MatchingPhotographer({
    required this.id,
    required this.username,
    required this.studioName,
    this.city = '',
  });

  final String id;
  final String username;
  final String studioName;
  final String city;

  factory MatchingPhotographer.fromJson(Map<String, dynamic> json) {
    return MatchingPhotographer(
      id: json['id'] as String? ?? json['_id'] as String? ?? '',
      username: json['username'] as String? ?? '',
      studioName: json['studioName'] as String? ??
          json['ownerName'] as String? ??
          json['username'] as String? ??
          '',
      city: json['city'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'studioName': studioName,
        'city': city,
      };
}

class PhotographerResponse {
  const PhotographerResponse({
    required this.id,
    required this.photographerId,
    required this.photographerUsername,
    required this.photographerStudioName,
    required this.photographerCity,
    required this.photographerPhone,
    required this.availability,
    required this.equipment,
    required this.services,
    required this.priceQuote,
    required this.notes,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String photographerId;
  final String photographerUsername;
  final String photographerStudioName;
  final String photographerCity;
  final String photographerPhone;
  final String availability;
  final String equipment;
  final String services;
  final String priceQuote;
  final String notes;
  final String status;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'photographerId': photographerId,
        'photographerUsername': photographerUsername,
        'photographerStudioName': photographerStudioName,
        'photographerCity': photographerCity,
        'photographerPhone': photographerPhone,
        'availability': availability,
        'equipment': equipment,
        'services': services,
        'priceQuote': priceQuote,
        'notes': notes,
        'status': status,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory PhotographerResponse.fromJson(Map<String, dynamic> json) {
    return PhotographerResponse(
      id: json['_id'] as String? ?? json['id'] as String? ?? '',
      photographerId: json['photographerId'] as String? ?? '',
      photographerUsername: json['photographerUsername'] as String? ?? '',
      photographerStudioName: json['photographerStudioName'] as String? ?? '',
      photographerCity: json['photographerCity'] as String? ?? '',
      photographerPhone: json['photographerPhone'] as String? ?? '',
      availability: json['availability'] as String? ?? '',
      equipment: json['equipment'] as String? ?? '',
      services: json['services'] as String? ?? '',
      priceQuote: json['priceQuote'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
      status: json['status'] as String? ?? 'submitted',
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String)?.toUtc() ?? DateTime.now().toUtc()
          : DateTime.now().toUtc(),
    );
  }
}

class PhotographerRequest {
  const PhotographerRequest({
    required this.id,
    required this.requesterId,
    required this.requesterUsername,
    required this.requesterStudioName,
    required this.title,
    required this.requirements,
    required this.description,
    required this.eventDate,
    required this.eventTime,
    required this.budget,
    required this.location,
    required this.status,
    this.acceptedResponseId,
    this.acceptedPhotographerId,
    this.responsesCount = 0,
    this.hasUserResponded = false,
    this.distanceKm,
    this.responses,
    this.myResponse,
    this.matchingPhotographers = const [],
    required this.createdAt,
  });

  final String id;
  final String requesterId;
  final String requesterUsername;
  final String requesterStudioName;
  final String title;
  final List<String> requirements;
  final String description;
  final String eventDate;
  final String eventTime;
  final String budget;
  final RequestLocation location;
  final String status;
  final String? acceptedResponseId;
  final String? acceptedPhotographerId;
  final int responsesCount;
  final bool hasUserResponded;
  final double? distanceKm;
  final List<PhotographerResponse>? responses;
  final PhotographerResponse? myResponse;
  final List<MatchingPhotographer> matchingPhotographers;
  final DateTime createdAt;

  bool get isOpen => status == 'open' || status == 'responses';
  bool get isAccepted => status == 'accepted';
  bool get isClosed => status == 'closed' || status == 'cancelled';

  Map<String, dynamic> toJson() => {
        'id': id,
        'requesterId': requesterId,
        'requesterUsername': requesterUsername,
        'requesterStudioName': requesterStudioName,
        'title': title,
        'requirements': requirements,
        'description': description,
        'eventDate': eventDate,
        'eventTime': eventTime,
        'budget': budget,
        'location': location.toJson(),
        'status': status,
        if (acceptedResponseId != null) 'acceptedResponseId': acceptedResponseId,
        if (acceptedPhotographerId != null) 'acceptedPhotographerId': acceptedPhotographerId,
        'responsesCount': responsesCount,
        'hasUserResponded': hasUserResponded,
        if (distanceKm != null) 'distanceKm': distanceKm,
        if (responses != null) 'responses': responses!.map((r) => r.toJson()).toList(),
        if (myResponse != null) 'myResponse': myResponse!.toJson(),
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory PhotographerRequest.fromJson(Map<String, dynamic> json) {
    final locationMap = json['location'] as Map<String, dynamic>? ?? {};
    final responsesList = json['responses'] as List<dynamic>?;
    final myResponseMap = json['myResponse'] as Map<String, dynamic>?;
    final matchesList = json['matchingPhotographers'] as List<dynamic>?;

    return PhotographerRequest(
      id: json['_id'] as String? ?? json['id'] as String? ?? '',
      requesterId: json['requesterId'] as String? ?? '',
      requesterUsername: json['requesterUsername'] as String? ?? '',
      requesterStudioName: json['requesterStudioName'] as String? ?? '',
      title: json['title'] as String? ?? '',
      requirements: (json['requirements'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      description: json['description'] as String? ?? '',
      eventDate: json['eventDate'] as String? ?? '',
      eventTime: json['eventTime'] as String? ?? '',
      budget: json['budget'] as String? ?? '',
      location: RequestLocation.fromJson(locationMap),
      status: json['status'] as String? ?? 'open',
      acceptedResponseId: json['acceptedResponseId'] as String?,
      acceptedPhotographerId: json['acceptedPhotographerId'] as String?,
      responsesCount: (json['responsesCount'] as num?)?.toInt() ?? (responsesList?.length ?? 0),
      hasUserResponded: json['hasUserResponded'] as bool? ?? false,
      distanceKm: (json['distanceKm'] as num?)?.toDouble(),
      responses: responsesList
          ?.map((r) => PhotographerResponse.fromJson(r as Map<String, dynamic>))
          .toList(),
      myResponse: myResponseMap != null ? PhotographerResponse.fromJson(myResponseMap) : null,
      matchingPhotographers: matchesList
              ?.map((m) => MatchingPhotographer.fromJson(m as Map<String, dynamic>))
              .toList() ??
          const [],
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String)?.toUtc() ?? DateTime.now().toUtc()
          : DateTime.now().toUtc(),
    );
  }
}
