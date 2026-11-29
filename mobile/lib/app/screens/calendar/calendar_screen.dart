import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/studio_event.dart';
import '../../providers/events_provider.dart';
import '../../providers/language_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/countdown_chip.dart';
import '../../widgets/month_calendar.dart';
import '../../widgets/monthly_financial_summary_sheet.dart';
import '../../widgets/studio_app_bar.dart';
import '../../widgets/studio_card.dart';
import '../events/create_event_sheet.dart';
import '../events/event_details_screen.dart';
import '../../routes/smooth_page_route.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen>
    with SingleTickerProviderStateMixin {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _selected = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
  );

  late AnimationController _enterController;

  static final _currency =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  static DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  @override
  void initState() {
    super.initState();
    _enterController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    )..forward();
  }

  @override
  void dispose() {
    _enterController.dispose();
    super.dispose();
  }

  Animation<double> _staggered(double begin, double end) =>
      CurvedAnimation(
        parent: _enterController,
        curve: Interval(begin, end, curve: Curves.easeOutCubic),
      );

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<EventsProvider>();
    final allEvents = provider.events;
    final today = _dateOnly(DateTime.now());

    final textMain = context.textMain;
    final textMuted = context.textMuted;
    final accent = context.accentColor;

    final dayEvents = allEvents.where((event) {
      return event.isOccurringOn(_selected);
    }).toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));

    final upcomingEvents = allEvents
        .where((event) {
          final eventEndDay = _dateOnly(event.effectiveEndsAt);
          final hasUpcomingStatus = event.status == EventStatus.upcoming ||
              event.status == EventStatus.inProgress;
          return hasUpcomingStatus && !eventEndDay.isBefore(today);
        })
        .toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));

    final marked = <DateTime>{};
    for (final event in allEvents) {
      marked.addAll(event.eventDays.map(_dateOnly));
    }

    final upcomingDays = <DateTime>{};
    for (final event in upcomingEvents) {
      upcomingDays.addAll(event.eventDays.map(_dateOnly));
    }
    final nearestUpcomingDay = upcomingEvents.isEmpty
        ? null
        : _dateOnly(upcomingEvents.first.startsAt);

    final eventRanges = <({DateTime start, DateTime end})>[];
    for (final e in allEvents) {
      if (e.additionalDates.isEmpty && e.isMultiDay) {
        eventRanges.add((
          start: DateTime(e.startsAt.year, e.startsAt.month, e.startsAt.day),
          end: DateTime(e.effectiveEndsAt.year, e.effectiveEndsAt.month, e.effectiveEndsAt.day),
        ));
      }
    }

    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(
            children: [
              StudioAppBar(
                title: context.tr('Calendar'),
                subtitle: context.tr('Booked sessions'),
                actions: [
                  IconButton(
                    tooltip: 'Jump to Date',
                    icon: Icon(Icons.calendar_month_outlined,
                        color: accent, size: 22),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _selected,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                        helpText: 'JUMP TO ANY DATE',
                      );
                      if (picked != null) {
                        setState(() {
                          _month = DateTime(picked.year, picked.month);
                          _selected = picked;
                        });
                      }
                    },
                  ),
                  IconButton(
                    tooltip: 'Book Shoot',
                    icon: Icon(Icons.add_circle_outline_rounded,
                        color: accent, size: 22),
                    onPressed: () => CreateEventSheet.show(context),
                  ),
                ],
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    4,
                    16,
                    130 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    // Calendar Card
                    FadeTransition(
                      opacity: _staggered(0.0, 0.35),
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.04),
                          end: Offset.zero,
                        ).animate(_staggered(0.0, 0.35)),
                        child: StudioCard(
                          borderRadius: 20,
                          padding: const EdgeInsets.all(16),
                          child: MonthCalendar(
                            visibleMonth: _month,
                            selectedDay: _selected,
                            markedDays: marked,
                            upcomingDays: upcomingDays,
                            nearestUpcomingDay: nearestUpcomingDay,
                            eventRanges: eventRanges,
                            onMonthChanged: (value) =>
                                setState(() => _month = value),
                            onDaySelected: (value) =>
                                setState(() => _selected = value),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Quick Financial Summary Banner
                    FadeTransition(
                      opacity: _staggered(0.10, 0.40),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => MonthlyFinancialSummarySheet.show(
                          context,
                          initialMonth: _month,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                                color: accent.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.insights_rounded,
                                  color: accent, size: 22),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      context.tr('Monthly Earnings'),
                                      style: TextStyle(
                                        color: textMain,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      "${context.tr('Income, expenses & profit for')} ${DateFormat('MMMM yyyy').format(_month)}",
                                      style: TextStyle(
                                        color: textMuted,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(Icons.arrow_forward_ios_rounded,
                                  color: accent, size: 14),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Selected Day Header
                    FadeTransition(
                      opacity: _staggered(0.15, 0.50),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              DateFormat('EEEE, d MMMM').format(_selected),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                color: textMain,
                                fontWeight: FontWeight.w700,
                                fontSize: 17,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 5),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                  color: accent.withValues(alpha: 0.28)),
                            ),
                            child: Text(
                              "${dayEvents.length} ${dayEvents.length == 1 ? context.tr('Shoot') : context.tr('Shoots')}",
                              style: TextStyle(
                                color: accent,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Day Events with smooth AnimatedSwitcher
                    FadeTransition(
                      opacity: _staggered(0.30, 0.70),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 240),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        child: KeyedSubtree(
                          key: ValueKey('${_selected.year}-${_selected.month}-${_selected.day}'),
                          child: dayEvents.isEmpty
                              ? StudioCard(
                                  borderRadius: 28,
                                  padding: const EdgeInsets.all(24),
                                  child: Center(
                                    child: Column(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(14),
                                          decoration: BoxDecoration(
                                            color: accent.withValues(alpha: 0.08),
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            Icons.event_available_outlined,
                                            color: textMuted.withValues(alpha: 0.6),
                                            size: 32,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Text(
                                          context.tr('No events on this day'),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(color: textMuted),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : Column(
                                  children: dayEvents
                                      .map(
                                        (event) => Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 12),
                                          child: _buildEventCard(context, event),
                                        ),
                                      )
                                      .toList(),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  int _currentShootDayNumber(StudioEvent event, DateTime day) {
    if (event.additionalDates.isNotEmpty) {
      final days = event.eventDays.map(_dateOnly).toList();
      final idx = days.indexOf(_dateOnly(day));
      return idx != -1 ? idx + 1 : 1;
    }
    final start = _dateOnly(event.startsAt);
    final current = _dateOnly(day);
    final diff = current.difference(start).inDays;
    return (diff >= 0 && diff < event.durationInDays) ? diff + 1 : 1;
  }
  void _openEventDetails(BuildContext context, StudioEvent event) {
    Navigator.of(context).push(
      SmoothPageRoute(
        builder: (_) => EventDetailsScreen(eventId: event.id),
      ),
    );
  }

  Widget _buildEventCard(BuildContext context, StudioEvent event) {
    final amountDue = event.remainingAmount;
    final amountText =
        amountDue > 0 ? _currency.format(amountDue) : context.tr('Paid in Full');
    final accent = context.accentColor;
    final textMain = context.textMain;
    final textMuted = context.textMuted;

    return StudioCard(
      borderRadius: 28,
      onTap: () => _openEventDetails(context, event),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Circular monogram
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      accent.withValues(alpha: 0.25),
                      accent.withValues(alpha: 0.08),
                    ],
                  ),
                  shape: BoxShape.circle,
                  border:
                      Border.all(color: accent.withValues(alpha: 0.30)),
                ),
                child: Center(
                  child: Text(
                    event.clientName.isNotEmpty
                        ? event.clientName.characters.first.toUpperCase()
                        : 'S',
                    style: TextStyle(
                      color: accent,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      event.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textMain,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      event.isMultiDay
                          ? '${event.clientName} · ${event.eventType} · ${event.dateRangeFormatted('d MMM')}'
                          : '${event.clientName} · ${event.eventType}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (event.isWithin7Days)
                CountdownChip(
                  daysLeft: event.daysUntilStart,
                  hoursLeft: event.hoursUntilStart,
                  compact: true,
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    event.eventType,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: accent,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Time & Location pill
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: context.innerBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              children: [
                Icon(Icons.schedule_rounded, size: 14, color: accent),
                const SizedBox(width: 6),
                Text(
                  event.isMultiDay
                      ? '${event.additionalDates.isNotEmpty ? "Session" : "Day"} ${_currentShootDayNumber(event, _selected)}/${event.durationInDays} · ${event.startTime} – ${event.endTime}'
                      : '${event.startTime} – ${event.endTime}',
                  style: TextStyle(
                      color: textMain,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 16),
                Icon(Icons.location_on_outlined,
                    size: 14, color: textMuted),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    event.location,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textMuted, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "${context.tr('Balance')}: $amountText",
                style: TextStyle(
                  color: amountDue > 0
                      ? AppColors.urgencyWarning(context)
                      : AppColors.pastelMint,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr('Details'),
                    style: TextStyle(
                      color: accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(Icons.arrow_forward_ios_rounded,
                      color: accent, size: 10),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
