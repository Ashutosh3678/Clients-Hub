import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/auth_provider.dart';
import '../../providers/events_provider.dart';
import '../../providers/invoices_provider.dart';
import '../../routes/smooth_page_route.dart';
import '../../services/global_search_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/monthly_financial_summary_sheet.dart';
import '../../widgets/uiverse_search_bar.dart';
import '../clients/client_details_screen.dart';
import '../events/event_details_screen.dart';
import '../invoice/invoice_preview_screen.dart';

/// Search across everything in the studio: events, clients, receipts,
/// payments, expenses, deliverables, monthly records and app shortcuts.
///
/// Records open their detail screen on top of search (back returns here).
/// Shortcuts close search first and are handed to [onOpenFeature], because
/// tab switching and Home-only pickers live on the Home screen.
class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({
    super.key,
    required this.onOpenFeature,
    this.initialQuery = '',
  });

  final void Function(AppFeature feature) onOpenFeature;
  final String initialQuery;

  static Future<void> open(
    BuildContext context, {
    required void Function(AppFeature feature) onOpenFeature,
  }) {
    return Navigator.of(context).push(
      SmoothPageRoute(
        builder: (_) => GlobalSearchScreen(onOpenFeature: onOpenFeature),
      ),
    );
  }

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  static const _maxRecent = 8;
  static const _suggestions = [
    'Upcoming',
    'Overdue',
    'Payment due',
    'Wedding',
    'UPI',
    'Pending deliverables',
  ];

  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  String _query = '';
  GlobalSearchType? _filter;
  List<String> _recent = const [];
  List<Object>? _cachedInputs;
  List<GlobalSearchResult>? _cachedResults;

  bool _sameInputs(List<Object> inputs) {
    final prev = _cachedInputs;
    if (prev == null || prev.length != inputs.length) return false;
    if (prev[0] != inputs[0]) return false; // query string
    // Providers hand out a fresh unmodifiable wrapper on every read, so
    // compare the records themselves (they are immutable and replaced on edit).
    for (var i = 1; i < inputs.length; i++) {
      final a = prev[i] as List;
      final b = inputs[i] as List;
      if (a.length != b.length) return false;
      for (var j = 0; j < a.length; j++) {
        if (!identical(a[j], b[j])) return false;
      }
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    _query = widget.initialQuery;
    _loadRecent();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ── Recent searches (per user, on this device) ─────────────────────────

  String get _recentKey {
    final userId = context.read<AuthProvider>().user?.id ?? 'anon';
    return 'global_search_recent_$userId';
  }

  Future<void> _loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() => _recent = prefs.getStringList(_recentKey) ?? const []);
    } catch (_) {}
  }

  Future<void> _rememberQuery() async {
    final q = _query.trim();
    if (q.length < 2) return;
    final next = [
      q,
      ..._recent.where((r) => r.toLowerCase() != q.toLowerCase()),
    ].take(_maxRecent).toList();
    setState(() => _recent = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentKey, next);
    } catch (_) {}
  }

  Future<void> _clearRecent() async {
    setState(() => _recent = const []);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_recentKey);
    } catch (_) {}
  }

  // ── Query handling ─────────────────────────────────────────────────────

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      setState(() {
        _query = value;
        _filter = null;
      });
    });
  }

  void _setQuery(String value) {
    _debounce?.cancel();
    _controller.text = value;
    _controller.selection = TextSelection.collapsed(offset: value.length);
    setState(() {
      _query = value;
      _filter = null;
    });
  }

  // ── Navigation ─────────────────────────────────────────────────────────

  Future<void> _open(GlobalSearchResult result) async {
    await _rememberQuery();
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    final navigator = Navigator.of(context);

    switch (result.type) {
      case GlobalSearchType.feature:
        navigator.pop();
        widget.onOpenFeature(result.feature!);
      case GlobalSearchType.event:
      case GlobalSearchType.payment:
      case GlobalSearchType.expense:
      case GlobalSearchType.deliverable:
        final event = result.event;
        if (event == null) return;
        navigator.push(
          SmoothPageRoute(
            builder: (_) => EventDetailsScreen(eventId: event.id),
          ),
        );
      case GlobalSearchType.client:
        navigator.push(
          SmoothPageRoute(
            builder: (_) => ClientDetailsScreen(clientId: result.client!.id),
          ),
        );
      case GlobalSearchType.invoice:
        navigator.push(
          SmoothPageRoute(
            builder: (_) => InvoicePreviewScreen(invoice: result.invoice!),
          ),
        );
      case GlobalSearchType.monthlySummary:
        final s = result.summary!;
        MonthlyFinancialSummarySheet.show(
          context,
          initialMonth: DateTime(s.year, s.month),
        );
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final events = context.watch<EventsProvider>();
    final invoices = context.watch<InvoicesProvider>();

    // Recompute only when the query or the underlying data changes
    // (not on filter-chip taps).
    final inputs = [
      _query,
      events.events,
      events.clients,
      invoices.invoices,
      events.monthlySummaries,
    ];
    final cached = _cachedResults;
    final List<GlobalSearchResult> results;
    if (cached != null && _sameInputs(inputs)) {
      results = cached;
    } else {
      results = GlobalSearchService.search(
        _query,
        events: events.events,
        clients: events.clients,
        invoices: invoices.invoices,
        monthlySummaries: events.monthlySummaries,
      );
      _cachedInputs = inputs;
      _cachedResults = results;
    }

    return Scaffold(
      backgroundColor: context.scaffoldBg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              children: [
                _buildSearchRow(context),
                if (_query.trim().isNotEmpty && results.isNotEmpty)
                  _buildFilterChips(context, results),
                Expanded(
                  child: _query.trim().isEmpty
                      ? _buildIdleState(context)
                      : results.isEmpty
                      ? _buildNoResults(context)
                      : _buildResults(context, results),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            icon: Icon(
              Icons.arrow_back_ios_new_rounded,
              color: context.textMain,
              size: 20,
            ),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: UiverseSearchBar(
              controller: _controller,
              focusNode: _focusNode,
              hintText: 'Search events, clients, receipts…',
              onChanged: _onChanged,
              onSubmitted: (value) {
                _setQuery(value);
                _rememberQuery();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChips(
    BuildContext context,
    List<GlobalSearchResult> results,
  ) {
    final counts = <GlobalSearchType, int>{};
    for (final r in results) {
      counts[r.type] = (counts[r.type] ?? 0) + 1;
    }
    final types = GlobalSearchType.values.where(counts.containsKey).toList();

    Widget chip(String label, GlobalSearchType? type) {
      final selected = _filter == type;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(label),
          selected: selected,
          showCheckmark: false,
          onSelected: (_) => setState(() => _filter = type),
          labelStyle: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : context.textSecondary,
          ),
          selectedColor: AppColors.sky,
          backgroundColor: context.innerBg,
          side: BorderSide(
            color: selected ? AppColors.sky : context.cardBorder,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
      );
    }

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          chip('All ${results.length}', null),
          for (final t in types) chip('${t.label} ${counts[t]}', t),
        ],
      ),
    );
  }

  Widget _buildResults(BuildContext context, List<GlobalSearchResult> results) {
    final visible = _filter == null
        ? results
        : results.where((r) => r.type == _filter).toList();

    // Group by type; groups ordered by their best match.
    final groups = <GlobalSearchType, List<GlobalSearchResult>>{};
    for (final r in visible) {
      groups.putIfAbsent(r.type, () => []).add(r);
    }
    final orderedTypes = groups.keys.toList()
      ..sort(
        (a, b) => groups[b]!.first.score.compareTo(groups[a]!.first.score),
      );

    final children = <Widget>[];
    for (final type in orderedTypes) {
      final items = groups[type]!;
      children.add(_SectionHeader(label: type.label, count: items.length));
      for (final r in items) {
        children.add(
          _ResultTile(result: r, query: _query, onTap: () => _open(r)),
        );
      }
      children.add(const SizedBox(height: 8));
    }

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: children,
    );
  }

  Widget _buildIdleState(BuildContext context) {
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (_recent.isNotEmpty) ...[
          Row(
            children: [
              Expanded(child: _SectionHeader(label: 'Recent searches')),
              TextButton(onPressed: _clearRecent, child: const Text('Clear')),
            ],
          ),
          for (final r in _recent)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.history_rounded,
                color: context.textMuted,
                size: 20,
              ),
              title: Text(
                r,
                style: TextStyle(color: context.textMain, fontSize: 14),
              ),
              trailing: Icon(
                Icons.north_west_rounded,
                color: context.textMuted,
                size: 16,
              ),
              onTap: () => _setQuery(r),
            ),
          const SizedBox(height: 12),
        ],
        _SectionHeader(label: 'Try searching for'),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in _suggestions)
              ActionChip(
                label: Text(s),
                onPressed: () => _setQuery(s),
                labelStyle: TextStyle(color: context.textMain, fontSize: 12.5),
                backgroundColor: context.innerBg,
                side: BorderSide(color: context.cardBorder),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          'Search by client or event name, place, date (e.g. "march"), amount, '
          'phone number, receipt number, payment method or status like "overdue". '
          'Small spelling mistakes are fine.',
          style: TextStyle(
            color: context.textMuted,
            fontSize: 12.5,
            height: 1.45,
          ),
        ),
      ],
    );
  }

  Widget _buildNoResults(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off_rounded, size: 48, color: context.textMuted),
            const SizedBox(height: 12),
            Text(
              'Nothing matches "${_query.trim()}"',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.textMain,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Try a client name, an event type, a month or an amount.',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.textMuted, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, this.count});

  final String label;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 10, 2, 6),
      child: Text(
        count == null ? label.toUpperCase() : '${label.toUpperCase()} · $count',
        style: TextStyle(
          color: context.textMuted,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({
    required this.result,
    required this.query,
    required this.onTap,
  });

  final GlobalSearchResult result;
  final String query;
  final VoidCallback onTap;

  static (IconData, Color) styleFor(GlobalSearchType type) => switch (type) {
    GlobalSearchType.feature => (Icons.bolt_rounded, const Color(0xFFFDBA74)),
    GlobalSearchType.event => (
      Icons.camera_alt_rounded,
      const Color(0xFF818CF8),
    ),
    GlobalSearchType.client => (Icons.person_rounded, const Color(0xFF93C5FD)),
    GlobalSearchType.invoice => (
      Icons.receipt_long_rounded,
      const Color(0xFFC084FC),
    ),
    GlobalSearchType.payment => (
      Icons.payments_rounded,
      const Color(0xFF6EE7B7),
    ),
    GlobalSearchType.expense => (
      Icons.shopping_bag_rounded,
      const Color(0xFFFCA5A5),
    ),
    GlobalSearchType.deliverable => (
      Icons.task_alt_rounded,
      const Color(0xFF67E8F9),
    ),
    GlobalSearchType.monthlySummary => (
      Icons.insights_rounded,
      const Color(0xFFFDE68A),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, color) = styleFor(result.type);
    final showMatched =
        result.matchedField != null &&
        result.type != GlobalSearchType.feature &&
        !const {
          'Title',
          'Name',
          'Kind',
          'Keywords',
        }.contains(result.matchedField);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: context.cardBorder),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.18),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: color, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _HighlightedText(
                        text: result.title,
                        query: query,
                        style: TextStyle(
                          color: context.textMain,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                        highlightColor: AppColors.sky,
                      ),
                      if (result.subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        _HighlightedText(
                          text: result.subtitle,
                          query: query,
                          style: TextStyle(
                            color: context.textSecondary,
                            fontSize: 12.5,
                          ),
                          highlightColor: AppColors.sky,
                        ),
                      ],
                      if (showMatched) ...[
                        const SizedBox(height: 3),
                        Text(
                          'Matched in ${result.matchedField!.toLowerCase()}',
                          style: TextStyle(
                            color: context.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (result.trailing != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    result.trailing!,
                    style: TextStyle(
                      color: context.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ] else
                  Icon(Icons.chevron_right_rounded, color: context.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bolds the parts of [text] that contain any query word (case-insensitive).
class _HighlightedText extends StatelessWidget {
  const _HighlightedText({
    required this.text,
    required this.query,
    required this.style,
    required this.highlightColor,
  });

  final String text;
  final String query;
  final TextStyle style;
  final Color highlightColor;

  @override
  Widget build(BuildContext context) {
    final words = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2)
        .map(RegExp.escape)
        .toList();
    if (words.isEmpty) {
      return Text(
        text,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    final pattern = RegExp(words.join('|'), caseSensitive: false);
    final spans = <TextSpan>[];
    var last = 0;
    for (final m in pattern.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start)));
      }
      spans.add(
        TextSpan(
          text: text.substring(m.start, m.end),
          style: TextStyle(color: highlightColor, fontWeight: FontWeight.w800),
        ),
      );
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
