import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Gold used for rating stars across the app.
const Color kStarColor = Color(0xFFFBBF24);

/// Read-only stars for a rating such as 4.3 (supports half stars).
class StarRatingDisplay extends StatelessWidget {
  const StarRatingDisplay({
    super.key,
    required this.rating,
    this.size = 16,
    this.color = kStarColor,
  });

  final double rating;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final empty = color.withValues(alpha: 0.35);
    return Semantics(
      label: '${rating.toStringAsFixed(1)} out of 5 stars',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 1; i <= 5; i++)
              Icon(
                rating >= i
                    ? Icons.star_rounded
                    : (rating >= i - 0.5
                          ? Icons.star_half_rounded
                          : Icons.star_outline_rounded),
                size: size,
                color: rating >= i - 0.5 ? color : empty,
              ),
          ],
        ),
      ),
    );
  }
}

/// Tap-to-choose 1–5 stars.
class StarRatingInput extends StatelessWidget {
  const StarRatingInput({
    super.key,
    required this.value,
    required this.onChanged,
    this.size = 40,
  });

  /// 0 = nothing chosen yet.
  final int value;
  final ValueChanged<int> onChanged;
  final double size;

  static const labels = ['Poor', 'Fair', 'Good', 'Very good', 'Excellent'];

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 1; i <= 5; i++)
          Semantics(
            button: true,
            selected: value == i,
            label: '$i star${i == 1 ? '' : 's'}, ${labels[i - 1]}',
            child: InkResponse(
              key: ValueKey('star_input_$i'),
              radius: size * 0.7,
              onTap: () {
                HapticFeedback.selectionClick();
                onChanged(i);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: AnimatedScale(
                  scale: value == i ? 1.15 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    i <= value
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    size: size,
                    color: i <= value
                        ? kStarColor
                        : kStarColor.withValues(alpha: 0.45),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Compact "★ 4.6 (12)" chip for lists. Shows "New" when unrated.
class RatingBadge extends StatelessWidget {
  const RatingBadge({
    super.key,
    required this.average,
    required this.count,
    this.fontSize = 11.5,
  });

  final double average;
  final int count;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final hasRatings = count > 0;
    return Semantics(
      label: hasRatings
          ? 'Rated ${average.toStringAsFixed(1)} out of 5 from $count ${count == 1 ? 'rating' : 'ratings'}'
          : 'No ratings yet',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: kStarColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: kStarColor.withValues(alpha: 0.35),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.star_rounded, size: fontSize + 2, color: kStarColor),
              const SizedBox(width: 2),
              Text(
                hasRatings ? '${average.toStringAsFixed(1)} ($count)' : 'New',
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  // Dark amber on light backgrounds, light amber on dark.
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFFFCD34D)
                      : const Color(0xFFB45309),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
