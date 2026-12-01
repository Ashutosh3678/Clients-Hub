import 'package:flutter/foundation.dart';

/// Who wrote a review.
@immutable
class ReviewAuthor {
  const ReviewAuthor({
    required this.id,
    this.username = '',
    this.studioName = '',
    this.ownerName = '',
    this.logoUrl = '',
  });

  final String id;
  final String username;
  final String studioName;
  final String ownerName;
  final String logoUrl;

  String get displayName => studioName.trim().isNotEmpty
      ? studioName
      : (ownerName.trim().isNotEmpty ? ownerName : username);

  factory ReviewAuthor.fromJson(Map<String, dynamic> json) => ReviewAuthor(
    id: json['id']?.toString() ?? '',
    username: json['username'] as String? ?? '',
    studioName: json['studioName'] as String? ?? '',
    ownerName: json['ownerName'] as String? ?? '',
    logoUrl: json['logoUrl'] as String? ?? '',
  );
}

/// One photographer's rating (1–5) and optional written review of another.
@immutable
class PhotographerReview {
  const PhotographerReview({
    required this.id,
    required this.rating,
    required this.reviewer,
    this.comment = '',
    this.createdAt,
    this.updatedAt,
    this.edited = false,
  });

  final String id;
  final int rating;
  final String comment;
  final ReviewAuthor reviewer;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final bool edited;

  factory PhotographerReview.fromJson(Map<String, dynamic> json) =>
      PhotographerReview(
        id: json['id']?.toString() ?? '',
        rating: (json['rating'] as num?)?.round().clamp(1, 5) ?? 1,
        comment: json['comment'] as String? ?? '',
        reviewer: ReviewAuthor.fromJson(
          (json['reviewer'] as Map?)?.cast<String, dynamic>() ?? const {},
        ),
        createdAt: DateTime.tryParse(
          json['createdAt']?.toString() ?? '',
        )?.toLocal(),
        updatedAt: DateTime.tryParse(
          json['updatedAt']?.toString() ?? '',
        )?.toLocal(),
        edited: json['edited'] == true,
      );
}

/// Average rating, number of ratings and how many of each star.
@immutable
class ReviewSummary {
  const ReviewSummary({
    this.average = 0,
    this.count = 0,
    this.breakdown = const {1: 0, 2: 0, 3: 0, 4: 0, 5: 0},
  });

  final double average;
  final int count;
  final Map<int, int> breakdown;

  bool get hasRatings => count > 0;

  /// "4.6" — one decimal, as shown next to the stars.
  String get averageLabel => average.toStringAsFixed(1);

  String get countLabel => count == 1 ? '1 rating' : '$count ratings';

  /// Share of ratings with [stars] (0..1), for the breakdown bars.
  double share(int stars) => count == 0 ? 0 : (breakdown[stars] ?? 0) / count;

  factory ReviewSummary.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const ReviewSummary();
    final raw = (json['breakdown'] as Map?) ?? const {};
    return ReviewSummary(
      average: (json['average'] as num?)?.toDouble() ?? 0,
      count: (json['count'] as num?)?.round() ?? 0,
      breakdown: {
        for (var s = 1; s <= 5; s++) s: (raw['$s'] as num?)?.round() ?? 0,
      },
    );
  }
}

/// A page of reviews plus the summary and the viewer's own review.
@immutable
class ReviewsPage {
  const ReviewsPage({
    required this.summary,
    required this.reviews,
    this.myReview,
    this.hasMore = false,
  });

  final ReviewSummary summary;
  final List<PhotographerReview> reviews;
  final PhotographerReview? myReview;
  final bool hasMore;

  factory ReviewsPage.fromJson(Map<String, dynamic> json) => ReviewsPage(
    summary: ReviewSummary.fromJson(
      (json['summary'] as Map?)?.cast<String, dynamic>(),
    ),
    reviews: ((json['reviews'] as List?) ?? const [])
        .whereType<Map>()
        .map((r) => PhotographerReview.fromJson(r.cast<String, dynamic>()))
        .toList(),
    myReview: json['myReview'] is Map
        ? PhotographerReview.fromJson(
            (json['myReview'] as Map).cast<String, dynamic>(),
          )
        : null,
    hasMore: json['hasMore'] == true,
  );
}
