import 'dart:math';

import 'package:intl/intl.dart';

import '../models/client.dart';
import '../models/invoice.dart';
import '../models/monthly_summary.dart';
import '../models/studio_event.dart';
import '../utils/fuzzy_search_utils.dart';

/// What kind of thing a search result points at.
enum GlobalSearchType {
  feature,
  event,
  client,
  invoice,
  payment,
  expense,
  deliverable,
  monthlySummary;

  String get label => switch (this) {
    GlobalSearchType.feature => 'Shortcuts',
    GlobalSearchType.event => 'Events',
    GlobalSearchType.client => 'Clients',
    GlobalSearchType.invoice => 'Receipts',
    GlobalSearchType.payment => 'Payments',
    GlobalSearchType.expense => 'Expenses',
    GlobalSearchType.deliverable => 'Deliverables',
    GlobalSearchType.monthlySummary => 'Monthly records',
  };
}

/// App screens and actions that can be reached from search.
enum AppFeature {
  newShoot,
  addPastEvent,
  upcomingEvents,
  pastEvents,
  calendar,
  receipts,
  clients,
  discover,
  requests,
  messages,
  notifications,
  profile,
  addPayment,
  addExpense,
  monthlySummary,
}

class AppFeatureEntry {
  const AppFeatureEntry({
    required this.feature,
    required this.title,
    required this.subtitle,
    required this.keywords,
  });

  final AppFeature feature;
  final String title;
  final String subtitle;

  /// Extra words people might type to reach this feature.
  final List<String> keywords;
}

/// Static catalogue of everything in the app that search can open.
const List<AppFeatureEntry> kAppFeatureEntries = [
  AppFeatureEntry(
    feature: AppFeature.newShoot,
    title: 'New shoot',
    subtitle: 'Create a new event or booking',
    keywords: [
      'create',
      'add',
      'new',
      'event',
      'booking',
      'shoot',
      'book',
      'schedule',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.addPastEvent,
    title: 'Add past event',
    subtitle: 'Record a shoot that already happened',
    keywords: [
      'past',
      'old',
      'previous',
      'completed',
      'history',
      'record',
      'add',
      'event',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.upcomingEvents,
    title: 'Upcoming events',
    subtitle: 'All shoots that are coming up',
    keywords: ['upcoming', 'next', 'future', 'events', 'shoots', 'schedule'],
  ),
  AppFeatureEntry(
    feature: AppFeature.pastEvents,
    title: 'Past events',
    subtitle: 'Completed and previous shoots',
    keywords: ['past', 'completed', 'done', 'previous', 'history', 'events'],
  ),
  AppFeatureEntry(
    feature: AppFeature.calendar,
    title: 'Calendar',
    subtitle: 'Month view of your bookings',
    keywords: [
      'calendar',
      'month',
      'date',
      'schedule',
      'availability',
      'dates',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.receipts,
    title: 'Receipts',
    subtitle: 'Create and manage receipts and invoices',
    keywords: [
      'receipt',
      'receipts',
      'invoice',
      'invoices',
      'bill',
      'billing',
      'estimate',
      'create',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.clients,
    title: 'Clients',
    subtitle: 'Your client list and enquiries',
    keywords: [
      'clients',
      'customers',
      'contacts',
      'enquiries',
      'inquiries',
      'leads',
      'people',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.discover,
    title: 'Discover photographers',
    subtitle: 'Find photographers near you',
    keywords: [
      'discover',
      'photographers',
      'nearby',
      'find',
      'explore',
      'network',
      'search',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.requests,
    title: 'Post requirement / Requests',
    subtitle: 'Post a requirement or reply to requests',
    keywords: [
      'post',
      'requirement',
      'requirements',
      'requests',
      'hire',
      'job',
      'jobs',
      'offers',
      'freelance',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.messages,
    title: 'Messages',
    subtitle: 'Encrypted chats with photographers',
    keywords: [
      'messages',
      'chat',
      'chats',
      'inbox',
      'conversation',
      'conversations',
      'dm',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.notifications,
    title: 'Notifications',
    subtitle: 'Reminders and alerts',
    keywords: ['notifications', 'alerts', 'reminders', 'bell'],
  ),
  AppFeatureEntry(
    feature: AppFeature.profile,
    title: 'Profile & settings',
    subtitle: 'Studio profile, password, theme, language',
    keywords: [
      'profile',
      'settings',
      'account',
      'studio',
      'logo',
      'password',
      'theme',
      'dark',
      'light',
      'language',
      'upi',
      'qr',
      'logout',
      'delete',
      'edit',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.addPayment,
    title: 'Add payment',
    subtitle: 'Record a payment against an event',
    keywords: [
      'payment',
      'payments',
      'paid',
      'received',
      'advance',
      'money',
      'collect',
      'add',
    ],
  ),
  AppFeatureEntry(
    feature: AppFeature.addExpense,
    title: 'Add expense',
    subtitle: 'Record a cost against an event',
    keywords: ['expense', 'expenses', 'cost', 'costs', 'spent', 'spend', 'add'],
  ),
  AppFeatureEntry(
    feature: AppFeature.monthlySummary,
    title: 'Monthly summary',
    subtitle: 'Earnings, expenses and profit by month',
    keywords: [
      'monthly',
      'summary',
      'earnings',
      'income',
      'profit',
      'revenue',
      'report',
      'finance',
      'finances',
    ],
  ),
];

class GlobalSearchResult {
  const GlobalSearchResult({
    required this.type,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.score,
    this.trailing,
    this.matchedField,
    this.event,
    this.client,
    this.invoice,
    this.summary,
    this.feature,
  });

  final GlobalSearchType type;
  final String id;
  final String title;
  final String subtitle;

  /// Relevance in 0..~1.2. Higher is better.
  final double score;

  /// Short right-hand detail such as an amount or status.
  final String? trailing;

  /// Label of the field that matched best (e.g. "Location", "Phone").
  final String? matchedField;

  /// The owning event for event, payment, expense and deliverable results.
  final StudioEvent? event;
  final Client? client;
  final Invoice? invoice;
  final MonthlySummary? summary;
  final AppFeature? feature;
}

/// A searchable text field with a weight (how much a hit here matters).
class _Field {
  const _Field(this.label, this.text, this.weight);
  final String label;
  final String text;
  final double weight;
}

class _Match {
  const _Match(this.score, this.label);
  final double score;
  final String? label;
}

/// Ranks everything in the user's studio data against a free-text query.
///
/// Matching rules, in order of strength:
///   • the whole query appears in a field (phrase hit)
///   • every query word matches some field — exact word, word prefix,
///     substring, or a typo-tolerant match (via [FuzzySearchUtils])
///   • digits-only queries also match phone numbers, receipt numbers and
///     amounts ("25000", "1003", "98765")
/// Months ("march", "mar 2026"), weekdays and status words ("overdue",
/// "paid", "upcoming") work because those are part of each record's text.
class GlobalSearchService {
  const GlobalSearchService._();

  static const int maxResultsPerType = 25;

  static final DateFormat _dayFmt = DateFormat('d MMMM yyyy');
  static final DateFormat _monthFmt = DateFormat('MMMM yyyy');
  static final DateFormat _shortFmt = DateFormat('d MMM yyyy');
  static final DateFormat _monthShort = DateFormat('MMM');
  static final DateFormat _weekday = DateFormat('EEEE');
  static final NumberFormat _money = NumberFormat.decimalPattern('en_IN');

  static String formatMoney(double value) => '₹${_money.format(value.round())}';

  static List<GlobalSearchResult> search(
    String rawQuery, {
    List<StudioEvent> events = const [],
    List<Client> clients = const [],
    List<Invoice> invoices = const [],
    List<MonthlySummary> monthlySummaries = const [],
    bool includeFeatures = true,
  }) {
    final query = FuzzySearchUtils.normalize(rawQuery);
    if (query.isEmpty) return const [];
    final tokens = query.split(' ').where((t) => t.isNotEmpty).toList();
    final digits = rawQuery.replaceAll(RegExp(r'[^0-9]'), '');
    // Numeric query: digits plus optional "INV", "Rs", "₹", "+91", separators.
    final isNumeric =
        digits.length >= 2 &&
        RegExp(r'^\d+$').hasMatch(
          rawQuery
              .toLowerCase()
              .replaceAll(RegExp(r'^(inv|rs\.?|₹|#)'), '')
              .replaceAll(RegExp(r'[\s,.+\-/#₹]'), ''),
        );

    final results = <GlobalSearchResult>[];

    void add(
      GlobalSearchType type,
      String id,
      String title,
      String subtitle,
      List<_Field> fields, {
      List<String> numbers = const [],
      String? trailing,
      StudioEvent? event,
      Client? client,
      Invoice? invoice,
      MonthlySummary? summary,
      AppFeature? feature,
      double boost = 0,
    }) {
      final match = _scoreRecord(query, tokens, fields);
      var score = match.score;
      var label = match.label;
      if (isNumeric) {
        final numeric = _scoreNumbers(digits, numbers);
        if (numeric > score) {
          score = numeric;
          label = 'Number';
        }
      }
      if (score <= 0) return;
      results.add(
        GlobalSearchResult(
          type: type,
          id: id,
          title: title,
          subtitle: subtitle,
          score: min(1.5, score + boost),
          trailing: trailing,
          matchedField: label,
          event: event,
          client: client,
          invoice: invoice,
          summary: summary,
          feature: feature,
        ),
      );
    }

    // ── Events and their children ─────────────────────────────────────────
    final now = DateTime.now();
    for (final e in events) {
      final dates = <DateTime>[e.startsAt, ...e.additionalDates, ?e.endsAt];
      final dateText = dates.map(_dateWords).join(' ');
      final isUpcoming =
          !e.startsAt.isBefore(DateTime(now.year, now.month, now.day)) &&
          e.status != EventStatus.completed &&
          e.status != EventStatus.cancelled;
      final timing = isUpcoming ? 'upcoming future next' : 'past previous';
      final remaining = e.remainingAmount;
      add(
        GlobalSearchType.event,
        e.id,
        e.title,
        [
          if (e.clientName.isNotEmpty) e.clientName,
          _shortFmt.format(e.startsAt),
          if (e.location.isNotEmpty) e.location,
        ].join(' · '),
        [
          _Field('Title', e.title, 1.0),
          _Field('Client', e.clientName, 0.95),
          _Field('Type', e.eventType, 0.85),
          _Field('Location', e.location, 0.8),
          _Field('Date', dateText, 0.7),
          _Field(
            'Status',
            '${e.status.label} ${e.status.name} $timing ${remaining > 0.01 ? 'due pending balance unpaid' : 'paid settled'}',
            0.6,
          ),
          _Field('Notes', e.notes, 0.45),
          _Field('Receipt items', e.receiptItems.join(' '), 0.5),
        ],
        numbers: [_amount(e.totalAmount), _amount(remaining)],
        trailing: formatMoney(e.totalAmount),
        event: e,
        // Upcoming work is what people look for most often.
        boost: isUpcoming ? 0.03 : 0,
      );

      for (final p in e.payments) {
        add(
          GlobalSearchType.payment,
          p.id,
          p.title.isNotEmpty ? p.title : 'Payment',
          '${e.title} · ${p.method.label} · ${_shortFmt.format(p.paidAt)}',
          [
            _Field('Payment', p.title, 0.9),
            _Field('Event', e.title, 0.75),
            _Field('Client', e.clientName, 0.7),
            _Field('Method', '${p.method.label} ${p.method.name}', 0.7),
            _Field('Reference', p.reference ?? '', 0.8),
            _Field('Date', _dateWords(p.paidAt), 0.6),
            _Field('Kind', 'payment paid received advance income', 0.5),
          ],
          numbers: [_amount(p.amount), p.reference ?? ''],
          trailing: formatMoney(p.amount),
          event: e,
        );
      }
      for (final x in e.expenses) {
        add(
          GlobalSearchType.expense,
          x.id,
          x.title.isNotEmpty ? x.title : 'Expense',
          '${e.title} · ${x.category} · ${_shortFmt.format(x.incurredAt)}',
          [
            _Field('Expense', x.title, 0.9),
            _Field('Category', x.category, 0.85),
            _Field('Event', e.title, 0.75),
            _Field('Date', _dateWords(x.incurredAt), 0.6),
            _Field('Kind', 'expense cost spent spend', 0.5),
          ],
          numbers: [_amount(x.amount)],
          trailing: formatMoney(x.amount),
          event: e,
        );
      }
      for (final d in e.deliverables) {
        add(
          GlobalSearchType.deliverable,
          d.id,
          d.title,
          '${e.title} · ${d.isCompleted ? 'Done' : 'Pending'}',
          [
            _Field('Deliverable', d.title, 0.9),
            _Field('Event', e.title, 0.7),
            _Field(
              'Status',
              d.isCompleted
                  ? 'done completed delivered'
                  : 'pending todo remaining',
              0.55,
            ),
            _Field('Kind', 'deliverable task album edit delivery', 0.45),
          ],
          trailing: d.isCompleted ? 'Done' : 'Pending',
          event: e,
        );
      }
    }

    // ── Clients ───────────────────────────────────────────────────────────
    for (final c in clients) {
      add(
        GlobalSearchType.client,
        c.id,
        c.name,
        [
          c.phone,
          if (c.email.isNotEmpty) c.email,
        ].where((s) => s.isNotEmpty).join(' · '),
        [
          _Field('Name', c.name, 1.0),
          _Field('Email', c.email, 0.8),
          _Field('Address', c.address, 0.7),
          _Field('Status', '${c.status.label} ${c.status.name}', 0.55),
          _Field('Notes', c.notes, 0.45),
          _Field('Kind', 'client customer contact', 0.4),
        ],
        numbers: [c.phone],
        trailing: c.status.label,
        client: c,
      );
    }

    // ── Receipts / invoices ──────────────────────────────────────────────
    for (final inv in invoices) {
      final number = inv.number;
      add(
        GlobalSearchType.invoice,
        inv.id,
        '${number.isNotEmpty ? '$number · ' : ''}${inv.eventName}',
        '${inv.contactName} · ${inv.statusLabel} · due ${_shortFmt.format(inv.dueDate)}',
        [
          _Field('Receipt no.', number, 1.0),
          _Field('Event', inv.eventName, 0.95),
          _Field('Contact', inv.contactName, 0.9),
          _Field('Items', inv.deliverables.map((d) => d.name).join(' '), 0.6),
          _Field('Address', inv.address, 0.55),
          _Field(
            'Status',
            '${inv.statusLabel} ${inv.status.name}${inv.isOverdue ? ' late' : ''}',
            0.65,
          ),
          _Field(
            'Date',
            '${_dateWords(inv.issuedOn)} ${_dateWords(inv.dueDate)}',
            0.55,
          ),
          _Field('Kind', 'receipt invoice bill', 0.45),
        ],
        numbers: [
          number,
          inv.phone,
          _amount(inv.total),
          _amount(inv.pendingAmount),
        ],
        trailing: formatMoney(inv.total),
        invoice: inv,
      );
    }

    // ── Monthly records ──────────────────────────────────────────────────
    for (final s in monthlySummaries) {
      final month = DateTime(s.year, s.month);
      add(
        GlobalSearchType.monthlySummary,
        s.id,
        _monthFmt.format(month),
        '${s.shootCount} shoots · booked ${formatMoney(s.totalBooked)} · spent ${formatMoney(s.totalExpenses)}',
        [
          _Field(
            'Month',
            '${_monthFmt.format(month)} ${_monthShort.format(month)}',
            1.0,
          ),
          _Field('Notes', s.notes, 0.5),
          _Field('Kind', 'monthly summary record earnings profit income', 0.45),
        ],
        numbers: [
          _amount(s.totalBooked),
          _amount(s.totalExpenses),
          '${s.year}',
        ],
        trailing: formatMoney(s.totalBooked - s.totalExpenses),
        summary: s,
      );
    }

    // ── App shortcuts ────────────────────────────────────────────────────
    if (includeFeatures) {
      for (final f in kAppFeatureEntries) {
        add(GlobalSearchType.feature, f.feature.name, f.title, f.subtitle, [
          _Field('Title', f.title, 1.0),
          _Field('Keywords', f.keywords.join(' '), 0.85),
          _Field('About', f.subtitle, 0.6),
        ], feature: f.feature);
      }
    }

    results.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

    // Cap each type so one huge category can't bury the rest.
    final perType = <GlobalSearchType, int>{};
    return results.where((r) {
      final n = (perType[r.type] ?? 0) + 1;
      perType[r.type] = n;
      return n <= maxResultsPerType;
    }).toList();
  }

  // ── Scoring ────────────────────────────────────────────────────────────

  static _Match _scoreRecord(
    String query,
    List<String> tokens,
    List<_Field> fields,
  ) {
    final normalized = <_Field>[
      for (final f in fields)
        if (f.text.trim().isNotEmpty)
          _Field(f.label, FuzzySearchUtils.normalize(f.text), f.weight),
    ];
    if (normalized.isEmpty) return const _Match(0, null);

    // Whole-phrase hit.
    double phrase = 0;
    String? phraseLabel;
    for (final f in normalized) {
      double s = 0;
      if (f.text == query) {
        s = 1.2;
      } else if (f.text.startsWith(query)) {
        s = 1.1;
      } else if (query.length >= 2 && f.text.contains(query)) {
        s = 1.0;
      }
      s *= f.weight;
      if (s > phrase) {
        phrase = s;
        phraseLabel = f.label;
      }
    }

    // Per-token hits (order-free, typo tolerant).
    double total = 0;
    int matched = 0;
    final labelHits = <String, double>{};
    for (final token in tokens) {
      double best = 0;
      String? bestLabel;
      for (final f in normalized) {
        final s = _tokenScore(token, f.text.split(' ')) * f.weight;
        if (s > best) {
          best = s;
          bestLabel = f.label;
        }
      }
      if (best > 0) {
        matched++;
        total += best;
        if (bestLabel != null) {
          labelHits[bestLabel] = (labelHits[bestLabel] ?? 0) + best;
        }
      }
    }

    final needed = tokens.length <= 2
        ? tokens.length
        : (tokens.length * 0.6).ceil();
    double tokenScore = 0;
    String? tokenLabel;
    if (matched >= needed && matched > 0) {
      tokenScore = (total / tokens.length) * (matched / tokens.length);
      if (labelHits.isNotEmpty) {
        tokenLabel = labelHits.entries
            .reduce((a, b) => a.value >= b.value ? a : b)
            .key;
      }
    }

    return phrase >= tokenScore
        ? _Match(phrase, phraseLabel)
        : _Match(tokenScore, tokenLabel);
  }

  static double _tokenScore(String q, List<String> words) {
    double best = 0;
    for (final w in words) {
      if (w.isEmpty) continue;
      double s = 0;
      if (w == q) {
        s = 1.0;
      } else if (w.startsWith(q)) {
        // Typing in progress: "wed" → "wedding".
        s = q.length >= 2 ? 0.9 : 0.5;
      } else if (q.length >= 3 && w.contains(q)) {
        s = 0.72;
      } else if (q.length >= 3 && FuzzySearchUtils.tokenFuzzyMatch(q, w)) {
        s = 0.55;
      }
      if (s > best) best = s;
      if (best >= 1.0) break;
    }
    return best;
  }

  static double _scoreNumbers(String digits, List<String> numbers) {
    double best = 0;
    for (final raw in numbers) {
      final n = raw.replaceAll(RegExp(r'[^0-9]'), '');
      if (n.isEmpty) continue;
      double s = 0;
      if (n == digits) {
        s = 1.1;
      } else if (digits.length >= 3 &&
          (n.endsWith(digits) || n.startsWith(digits))) {
        s = 0.85;
      } else if (digits.length >= 4 && n.contains(digits)) {
        s = 0.7;
      }
      if (s > best) best = s;
    }
    return best;
  }

  static String _amount(double v) => v.round().toString();

  /// "14 March 2026 Mar Saturday" — lets people search dates in plain words.
  static String _dateWords(DateTime d) =>
      '${_dayFmt.format(d)} ${_monthShort.format(d)} ${_weekday.format(d)}';
}
