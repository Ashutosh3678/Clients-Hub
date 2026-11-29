import 'dart:convert';
import 'package:http/http.dart' as http;

import '../models/photographer_request.dart';
import 'api_config.dart';

class PhotographerRequestService {
  PhotographerRequestService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  Map<String, String> _headers(String token) => {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      };

  /// Creates a new photographer request with structured location.
  Future<PhotographerRequest> createRequest({
    required String token,
    required String title,
    required String description,
    required String eventDate,
    String eventTime = '',
    String budget = '',
    required RequestLocation location,
    List<String> requirements = const [],
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/photographer-requests');
    final body = jsonEncode({
      'title': title.trim(),
      'description': description.trim(),
      'eventDate': eventDate.trim(),
      'eventTime': eventTime.trim(),
      'budget': budget.trim(),
      'requirements': requirements,
      'location': location.toJson(),
    });

    final response = await _client.post(uri, headers: _headers(token), body: body);
    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200 && response.statusCode != 201) {
      throw Exception(data['message'] ?? 'Failed to create request');
    }

    final reqMap = Map<String, dynamic>.from(data['request'] as Map<String, dynamic>);
    if (data['matchingPhotographers'] != null && reqMap['matchingPhotographers'] == null) {
      reqMap['matchingPhotographers'] = data['matchingPhotographers'];
    }

    return PhotographerRequest.fromJson(reqMap);
  }

  /// Discovers open requests matching geographic proximity or location hierarchy.
  Future<List<PhotographerRequest>> getNearbyRequests({
    required String token,
    double? latitude,
    double? longitude,
    String? city,
    String? district,
    String? state,
    int maxDistanceKm = 100,
    List<String> requirements = const [],
  }) async {
    final params = <String, String>{
      'maxDistanceKm': maxDistanceKm.toString(),
    };
    if (latitude != null && !latitude.isNaN) params['lat'] = latitude.toString();
    if (longitude != null && !longitude.isNaN) params['lng'] = longitude.toString();
    if (city != null && city.trim().isNotEmpty) params['city'] = city.trim();
    if (district != null && district.trim().isNotEmpty) params['district'] = district.trim();
    if (state != null && state.trim().isNotEmpty) params['state'] = state.trim();
    if (requirements.isNotEmpty) params['requirements'] = requirements.join(',');

    final uri = Uri.parse('${ApiConfig.baseUrl}/photographer-requests/nearby')
        .replace(queryParameters: params);
    final response = await _client.get(uri, headers: _headers(token));
    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      throw Exception(data['message'] ?? 'Failed to fetch nearby requests');
    }

    final list = data['requests'] as List<dynamic>? ?? [];
    return list
        .map((r) => PhotographerRequest.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  /// Fetches requests created by the current user.
  Future<List<PhotographerRequest>> getMyRequests({required String token}) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/photographer-requests/my');
    final response = await _client.get(uri, headers: _headers(token));
    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      throw Exception(data['message'] ?? 'Failed to fetch your requests');
    }

    final list = data['requests'] as List<dynamic>? ?? [];
    return list
        .map((r) => PhotographerRequest.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  /// Fetches request details by id. Includes full responses if caller is owner.
  Future<PhotographerRequest> getRequestById({
    required String token,
    required String id,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/photographer-requests/$id');
    final response = await _client.get(uri, headers: _headers(token));
    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      throw Exception(data['message'] ?? 'Failed to fetch request');
    }

    return PhotographerRequest.fromJson(data['request'] as Map<String, dynamic>);
  }

  /// Submits a photographer response to an open request. Returns the updated request.
  Future<PhotographerRequest> submitResponse({
    required String token,
    required String requestId,
    required String availability,
    String equipment = '',
    String services = '',
    String priceQuote = '',
    String notes = '',
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/photographer-requests/$requestId/responses');
    final body = jsonEncode({
      'availability': availability.trim(),
      'equipment': equipment.trim(),
      'services': services.trim(),
      'priceQuote': priceQuote.trim(),
      'notes': notes.trim(),
    });

    final response = await _client.post(uri, headers: _headers(token), body: body);
    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200 && response.statusCode != 201) {
      throw Exception(data['message'] ?? 'Failed to submit response');
    }

    // Backend returns the updated request (which now includes hasUserResponded: true)
    if (data.containsKey('request')) {
      return PhotographerRequest.fromJson(data['request'] as Map<String, dynamic>);
    }
    // Fallback: re-fetch the request
    return getRequestById(token: token, id: requestId);
  }

  /// Accepts a photographer response (requester only).
  Future<PhotographerRequest> acceptResponse({
    required String token,
    required String requestId,
    required String responseId,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/photographer-requests/$requestId/accept/$responseId');
    final response = await _client.post(uri, headers: _headers(token));
    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      throw Exception(data['message'] ?? 'Failed to accept response');
    }

    return PhotographerRequest.fromJson(data['request'] as Map<String, dynamic>);
  }

  /// Updates request status (e.g. 'closed', 'cancelled').
  Future<PhotographerRequest> updateStatus({
    required String token,
    required String requestId,
    required String status,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/photographer-requests/$requestId/status');
    final body = jsonEncode({'status': status});
    final response = await _client.patch(uri, headers: _headers(token), body: body);
    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      throw Exception(data['message'] ?? 'Failed to update request status');
    }

    return PhotographerRequest.fromJson(data['request'] as Map<String, dynamic>);
  }

  /// Updates an existing photographer request (requester only).
  Future<PhotographerRequest> updateRequest({
    required String token,
    required String requestId,
    String? title,
    String? description,
    String? eventDate,
    String? eventTime,
    String? budget,
    RequestLocation? location,
    List<String>? requirements,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/photographer-requests/$requestId');
    final bodyMap = <String, dynamic>{};
    if (title != null) bodyMap['title'] = title.trim();
    if (description != null) bodyMap['description'] = description.trim();
    if (eventDate != null) bodyMap['eventDate'] = eventDate.trim();
    if (eventTime != null) bodyMap['eventTime'] = eventTime.trim();
    if (budget != null) bodyMap['budget'] = budget.trim();
    if (requirements != null) bodyMap['requirements'] = requirements;
    if (location != null) bodyMap['location'] = location.toJson();

    final response = await _client.put(
      uri,
      headers: _headers(token),
      body: jsonEncode(bodyMap),
    );
    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      throw Exception(data['message'] ?? 'Failed to update request');
    }

    final reqMap = Map<String, dynamic>.from(data['request'] as Map<String, dynamic>);
    return PhotographerRequest.fromJson(reqMap);
  }

  /// Deletes a photographer request (requester only).
  Future<void> deleteRequest({
    required String token,
    required String requestId,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/photographer-requests/$requestId');
    final response = await _client.delete(uri, headers: _headers(token));
    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      throw Exception(data['message'] ?? 'Failed to delete request');
    }
  }
}
