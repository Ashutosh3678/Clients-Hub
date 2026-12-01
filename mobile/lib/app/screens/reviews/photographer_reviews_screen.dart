import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/photographer_review.dart';
import '../../providers/auth_provider.dart';
import '../../services/api_service.dart';
import '../../services/review_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/studio_app_bar.dart';
import 'photographer_reviews_section.dart';
import 'review_editor_sheet.dart';

/// Every review of a photographer, newest first, loading more on scroll.
class PhotographerReviewsScreen extends StatefulWidget {
  const PhotographerReviewsScreen({
    super.key,
    required this.photographerId,
    required this.photographerName,
    this.onSummaryChanged,
    this.service,
  });

  final String photographerId;
  final String photographerName;
  final ValueChanged<ReviewSummary>? onSummaryChanged;
  final ReviewService? service;

  @override
  State<PhotographerReviewsScreen> createState() =>
      _PhotographerReviewsScreenState();
}

class _PhotographerReviewsScreenState extends State<PhotographerReviewsScreen> {
  static const _pageSize = 20;

  late final ReviewService _service = widget.service ?? ReviewService();
  final ScrollController _scroll = ScrollController();
  final List<PhotographerReview> _reviews = [];
  ReviewSummary _summary = const ReviewSummary();
  PhotographerReview? _mine;
  bool _hasMore = true;
  bool _loading = false;
  String? _error;

  bool get _isOwnProfile =>
      context.read<AuthProvider>().user?.id == widget.photographerId;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) {
        _loadMore();
      }
    });
    _reload();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    _reviews.clear();
    _hasMore = true;
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    final token = context.read<AuthProvider>().token;
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final before = _reviews.isEmpty
          ? null
          : (_reviews.last.updatedAt ?? _reviews.last.createdAt);
      final page = await _service.list(
        token: token,
        photographerId: widget.photographerId,
        limit: _pageSize,
        before: before,
      );
      if (!mounted) return;
      setState(() {
        _summary = page.summary;
        _mine = page.myReview;
        _reviews.addAll(
          page.reviews.where((r) => _reviews.every((x) => x.id != r.id)),
        );
        _hasMore = page.hasMore;
      });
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
      existing: _mine,
      service: _service,
    );
    if (result == null || !mounted) return;
    widget.onSummaryChanged?.call(result.summary);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.scaffoldBg,
      body: SafeArea(
        child: Column(
          children: [
            StudioAppBar(
              title: 'Reviews',
              subtitle: widget.photographerName,
              leading: IconButton(
                tooltip: 'Back',
                icon: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  color: context.textMain,
                  size: 20,
                ),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _reload,
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    RatingSummaryCard(summary: _summary),
                    if (!_isOwnProfile) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _openEditor,
                        icon: Icon(
                          _mine == null
                              ? Icons.star_outline_rounded
                              : Icons.edit_rounded,
                          size: 18,
                        ),
                        label: Text(
                          _mine == null ? 'Rate & review' : 'Edit your review',
                        ),
                      ),
                    ],
                    for (final review in _reviews) ...[
                      const SizedBox(height: 10),
                      ReviewTile(
                        review: review,
                        isMine: review.id == _mine?.id,
                      ),
                    ],
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Center(
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _error!,
                                style: TextStyle(color: context.textMuted),
                              ),
                            ),
                            TextButton(
                              onPressed: _loadMore,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    if (!_loading && _error == null && _reviews.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: Text(
                          'No written reviews yet.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: context.textMuted),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
