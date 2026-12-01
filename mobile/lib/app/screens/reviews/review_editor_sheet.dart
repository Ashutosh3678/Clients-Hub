import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../models/photographer_review.dart';
import '../../providers/auth_provider.dart';
import '../../services/api_service.dart';
import '../../services/review_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/title_case_formatter.dart';
import '../../widgets/star_rating.dart';

/// What happened in the editor.
class ReviewEditResult {
  const ReviewEditResult({
    required this.summary,
    this.review,
    this.deleted = false,
  });

  final ReviewSummary summary;
  final PhotographerReview? review;
  final bool deleted;
}

/// Bottom sheet to rate a photographer 1–5 stars with an optional review.
/// Pre-filled when editing; offers "Delete review" for an existing one.
class ReviewEditorSheet extends StatefulWidget {
  const ReviewEditorSheet({
    super.key,
    required this.photographerId,
    required this.photographerName,
    this.existing,
    this.service,
  });

  final String photographerId;
  final String photographerName;
  final PhotographerReview? existing;
  final ReviewService? service;

  static Future<ReviewEditResult?> show(
    BuildContext context, {
    required String photographerId,
    required String photographerName,
    PhotographerReview? existing,
    ReviewService? service,
  }) {
    return showModalBottomSheet<ReviewEditResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ReviewEditorSheet(
        photographerId: photographerId,
        photographerName: photographerName,
        existing: existing,
        service: service,
      ),
    );
  }

  @override
  State<ReviewEditorSheet> createState() => _ReviewEditorSheetState();
}

class _ReviewEditorSheetState extends State<ReviewEditorSheet> {
  static const _maxLength = 1000;

  late int _rating = widget.existing?.rating ?? 0;
  late final TextEditingController _comment = TextEditingController(
    text: widget.existing?.comment ?? '',
  );
  late final ReviewService _service = widget.service ?? ReviewService();
  bool _saving = false;

  bool get _isEdit => widget.existing != null;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  String? get _token => context.read<AuthProvider>().token;

  Future<void> _save() async {
    if (_rating == 0) {
      AppSnackBar.info(context, 'Tap the stars to choose a rating.');
      return;
    }
    final token = _token;
    if (token == null) return;
    setState(() => _saving = true);
    try {
      final (review, summary) = await _service.save(
        token: token,
        photographerId: widget.photographerId,
        rating: _rating,
        comment: _comment.text,
      );
      if (!mounted) return;
      AppSnackBar.success(
        context,
        _isEdit
            ? 'Review updated'
            : 'Thanks for rating ${widget.photographerName}',
      );
      Navigator.of(
        context,
      ).pop(ReviewEditResult(summary: summary, review: review));
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete your review?'),
        content: Text(
          'Your rating of ${widget.photographerName} will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final token = _token;
    if (token == null) return;
    setState(() => _saving = true);
    try {
      final summary = await _service.delete(
        token: token,
        photographerId: widget.photographerId,
      );
      if (!mounted) return;
      AppSnackBar.success(context, 'Review deleted');
      Navigator.of(
        context,
      ).pop(ReviewEditResult(summary: summary, deleted: true));
    } on ApiException catch (e) {
      if (mounted) AppSnackBar.error(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: context.cardBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border.all(color: context.cardBorder),
        ),
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 4.5,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: context.textMuted.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                Text(
                  _isEdit
                      ? 'Edit your review'
                      : 'Rate ${widget.photographerName}',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: context.textMain,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'How was working with ${widget.photographerName}?',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    color: context.textMuted,
                  ),
                ),
                const SizedBox(height: 18),
                StarRatingInput(
                  value: _rating,
                  onChanged: (v) => setState(() => _rating = v),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 20,
                  child: Text(
                    _rating == 0
                        ? 'Tap a star'
                        : StarRatingInput.labels[_rating - 1],
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _rating == 0
                          ? context.textMuted
                          : const Color(0xFFD97706),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('review_comment_field'),
                  controller: _comment,
                  maxLines: 4,
                  minLines: 3,
                  maxLength: _maxLength,
                  textCapitalization: TextCapitalization.words,
                  inputFormatters: const [TitleCaseTextFormatter()],
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    color: context.textMain,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Review (optional)',
                    hintText: 'Quality, punctuality, communication, equipment…',
                    alignLabelWithHint: true,
                    filled: true,
                    fillColor: context.inputBg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: context.inputBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: context.inputFocusBorder,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  key: const ValueKey('review_submit_button'),
                  onPressed: _saving ? null : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.sky,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          _isEdit ? 'Update review' : 'Submit review',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                ),
                if (_isEdit) ...[
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: _saving ? null : _delete,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Delete review'),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
