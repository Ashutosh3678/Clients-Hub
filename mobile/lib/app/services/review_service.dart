import '../models/photographer_review.dart';
import 'api_service.dart';

/// Ratings & reviews between photographers (/api/photographers/:id/reviews).
class ReviewService {
  ReviewService({ApiService? api}) : _api = api ?? ApiService();

  final ApiService _api;

  String _path(String photographerId) =>
      '/photographers/${Uri.encodeComponent(photographerId)}/reviews';

  /// Newest reviews first. Pass the last review's [before] date to page.
  Future<ReviewsPage> list({
    required String token,
    required String photographerId,
    int limit = 20,
    DateTime? before,
  }) async {
    final query = <String>[
      'limit=$limit',
      if (before != null)
        'before=${Uri.encodeComponent(before.toUtc().toIso8601String())}',
    ].join('&');
    final payload = await _api.get(
      '${_path(photographerId)}?$query',
      token: token,
    );
    return ReviewsPage.fromJson(payload);
  }

  /// Creates or updates the signed-in photographer's review.
  Future<(PhotographerReview, ReviewSummary)> save({
    required String token,
    required String photographerId,
    required int rating,
    String comment = '',
  }) async {
    final payload = await _api.put(_path(photographerId), {
      'rating': rating,
      'comment': comment.trim(),
    }, token: token);
    return (
      PhotographerReview.fromJson(
        (payload['review'] as Map).cast<String, dynamic>(),
      ),
      ReviewSummary.fromJson(
        (payload['summary'] as Map?)?.cast<String, dynamic>(),
      ),
    );
  }

  /// Removes the signed-in photographer's review.
  Future<ReviewSummary> delete({
    required String token,
    required String photographerId,
  }) async {
    final payload = await _api.delete(_path(photographerId), token: token);
    return ReviewSummary.fromJson(
      (payload['summary'] as Map?)?.cast<String, dynamic>(),
    );
  }
}
