import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/photographer_review.dart';
import '../../providers/auth_provider.dart';
import '../../routes/smooth_page_route.dart';
import '../../services/api_config.dart';
import '../../services/api_service.dart';
import '../../services/review_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/star_rating.dart';
import 'photographer_reviews_screen.dart';
import 'review_editor_sheet.dart';

/// Ratings block for a photographer profile: average, star breakdown, the
/// newest reviews and a "Rate & review" / "Edit your review" button.
/// Hidden rate button on your own profile.
class PhotographerReviewsSection extends StatefulWidget {
  const PhotographerReviewsSection({
    super.key,
    required this.photographerId,
    required this.photographerName,
    this.onSummaryChanged,
    this.service,
    this.previewCount = 3,
  });

  final String photographerId;
  final String photographerName;

  /// Called after the viewer adds, edits or deletes their review so lists
  /// (e.g. Discover cards) can refresh the badge without reloading.
  final ValueChanged<ReviewSummary>? onSummaryChanged;
  final ReviewService? service;
  final int previewCount;

  @override
  State<PhotographerReviewsSection> createState() =>
      _PhotographerReviewsSectionState();
}

class _PhotographerReviewsSectionState
    extends State<PhotographerReviewsSection> {
  late final ReviewService _service = widget.service ?? ReviewService();
  ReviewsPage? _page;
  String? _error;
  bool _loading = true;

  bool get _isOwnProfile =>
      context.read<AuthProvider>().user?.id == widget.photographerId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = context.read<AuthProvider>().token;
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _service.list(
        token: token,
        photographerId: widget.photographerId,
        limit: widget.previewCount,
      );
      if (mounted) setState(() => _page = page);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openEditor() async {
    final result = await ReviewEditorSheet.show(
      context,
      photographerId: widget.photographerId,
      photographerName: widget.photographerName,
      existing: _page?.myReview,
      service: _service,
    );
    if (result == null || !mounted) return;
    widget.onSummaryChanged?.call(result.summary);
    await _load();
  }

  void _openAll() {
    Navigator.of(context).push(
      SmoothPageRoute(
        builder: (_) => PhotographerReviewsScreen(
          photographerId: widget.photographerId,
          photographerName: widget.photographerName,
          onSummaryChanged: widget.onSummaryChanged,
          service: _service,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final summary = page?.summary ?? const ReviewSummary();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              'Ratings & reviews',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: context.textMuted,
              ),
            ),
            const Spacer(),
            if (page != null && summary.count > widget.previewCount)
              TextButton(
                onPressed: _openAll,
                child: Text('See all ${summary.count}'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (_loading && page == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (_error != null && page == null)
          Row(
            children: [
              Expanded(
                child: Text(
                  _error!,
                  style: TextStyle(color: context.textMuted, fontSize: 12.5),
                ),
              ),
              TextButton(onPressed: _load, child: const Text('Retry')),
            ],
          )
        else ...[
          RatingSummaryCard(summary: summary),
          if (!_isOwnProfile) ...[
            const SizedBox(height: 10),
            _MyReviewButton(myReview: page?.myReview, onPressed: _openEditor),
          ],
          for (final review
              in page?.reviews ?? const <PhotographerReview>[]) ...[
            const SizedBox(height: 10),
            ReviewTile(review: review, isMine: review.id == page?.myReview?.id),
          ],
        ],
      ],
    );
  }
}

class _MyReviewButton extends StatelessWidget {
  const _MyReviewButton({required this.myReview, required this.onPressed});

  final PhotographerReview? myReview;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final mine = myReview;
    return OutlinedButton.icon(
      key: const ValueKey('rate_photographer_button'),
      onPressed: onPressed,
      icon: Icon(
        mine == null ? Icons.star_outline_rounded : Icons.edit_rounded,
        size: 18,
      ),
      label: Text(
        mine == null ? 'Rate & review' : 'Edit your review (${mine.rating}★)',
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFFD97706),
        side: BorderSide(color: kStarColor.withValues(alpha: 0.6)),
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

/// Big average + stars + per-star bars.
class RatingSummaryCard extends StatelessWidget {
  const RatingSummaryCard({super.key, required this.summary});

  final ReviewSummary summary;

  @override
  Widget build(BuildContext context) {
    if (!summary.hasRatings) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.innerBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.cardBorder),
        ),
        child: Row(
          children: [
            const StarRatingDisplay(rating: 0, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'No ratings yet — be the first to rate.',
                style: TextStyle(color: context.textMuted, fontSize: 12.5),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.innerBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.cardBorder),
      ),
      child: Row(
        children: [
          Column(
            children: [
              Text(
                summary.averageLabel,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: context.textMain,
                  height: 1,
                ),
              ),
              const SizedBox(height: 6),
              StarRatingDisplay(rating: summary.average, size: 14),
              const SizedBox(height: 4),
              Text(
                summary.countLabel,
                style: TextStyle(color: context.textMuted, fontSize: 11.5),
              ),
            ],
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              children: [
                for (var stars = 5; stars >= 1; stars--)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1.5),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 12,
                          child: Text(
                            '$stars',
                            style: TextStyle(
                              color: context.textMuted,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: summary.share(stars),
                              minHeight: 6,
                              color: kStarColor,
                              backgroundColor: kStarColor.withValues(
                                alpha: 0.15,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 22,
                          child: Text(
                            '${summary.breakdown[stars] ?? 0}',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              color: context.textMuted,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One review: reviewer, stars, date and text.
class ReviewTile extends StatelessWidget {
  const ReviewTile({super.key, required this.review, this.isMine = false});

  final PhotographerReview review;
  final bool isMine;

  @override
  Widget build(BuildContext context) {
    final author = review.reviewer;
    final logo = ApiConfig.resolveMedia(author.logoUrl);
    final date = review.updatedAt ?? review.createdAt;
    final initial = author.displayName.isEmpty
        ? '?'
        : author.displayName.substring(0, 1).toUpperCase();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isMine
              ? kStarColor.withValues(alpha: 0.55)
              : context.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: AppColors.sky.withValues(alpha: 0.2),
                foregroundImage: logo.startsWith('http')
                    ? NetworkImage(logo)
                    : null,
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: AppColors.sky,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isMine
                          ? '${author.displayName} (you)'
                          : author.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: context.textMain,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        StarRatingDisplay(
                          rating: review.rating.toDouble(),
                          size: 13,
                        ),
                        if (date != null) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '${DateFormat('d MMM yyyy').format(date)}${review.edited ? ' · edited' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: context.textMuted,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (review.comment.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              review.comment.trim(),
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                color: context.textMain,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
