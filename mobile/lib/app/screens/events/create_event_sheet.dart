import '../../providers/language_provider.dart';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/client.dart';
import '../../models/studio_event.dart';
import '../../providers/auth_provider.dart';
import '../../providers/events_provider.dart';
import '../../services/api_service.dart';
import '../../services/location_search_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/app_image_picker.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/geo_distance_utils.dart';
import '../../utils/validators.dart';
import '../../widgets/location_search_field.dart';
import '../../widgets/studio_button.dart';
import '../../widgets/studio_text_field.dart';
import '../profile/profile_screen.dart';
import '../../utils/title_case_formatter.dart';

enum _DateMode { singleDay, dateRange, continuesAfter }

class CreateEventSheet extends StatefulWidget {
  final Client? initialClient;

  const CreateEventSheet({
    super.key,
    this.initialClient,
  });

  static Future<void> show(BuildContext context, {Client? initialClient}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.65),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => CreateEventSheet(initialClient: initialClient),
    );
  }

  @override
  State<CreateEventSheet> createState() => _CreateEventSheetState();
}

class _CreateEventSheetState extends State<CreateEventSheet> {
  final _formKey = GlobalKey<FormState>();
  final ScrollController _scrollController = ScrollController();
  String? _formValidationError;
  bool _isSubmitting = false;

  Client? _selectedClient;

  final _nameController = TextEditingController();
  final _clientController = TextEditingController();
  final _phoneController = TextEditingController();
  final _locationController = TextEditingController();
  double? _eventLatitude;
  double? _eventLongitude;
  final _notesController = TextEditingController();
  final _totalAmountController = TextEditingController();
  final _advanceController = TextEditingController();
  final _customEventTypeController = TextEditingController();
  final List<TextEditingController> _receiptItemControllers = [
    TextEditingController()
  ];
  final List<FocusNode> _receiptItemFocusNodes = [FocusNode()];

  // ── Date mode ──────────────────────────────────────────────────────────────
  _DateMode _dateMode = _DateMode.singleDay;
  final List<DateTime> _continuationDates = [];

  String _eventType = 'Wedding';
  DateTime _startDate = DateTime.now().add(const Duration(days: 3));
  DateTime _endDate = DateTime.now().add(const Duration(days: 3));

  /// The effective end date depending on current date mode.
  DateTime get _effectiveEndDate {
    switch (_dateMode) {
      case _DateMode.singleDay:
        return _startDate;
      case _DateMode.dateRange:
        return _endDate.isBefore(_startDate) ? _startDate : _endDate;
      case _DateMode.continuesAfter:
        return _continuationDates.isNotEmpty ? _continuationDates.last : _startDate;
    }
  }

  int get _durationInDays {
    if (_dateMode == _DateMode.continuesAfter) {
      return 1 + _continuationDates.length;
    }
    final start = DateTime(_startDate.year, _startDate.month, _startDate.day);
    final end = DateTime(
      _effectiveEndDate.year,
      _effectiveEndDate.month,
      _effectiveEndDate.day,
    );
    final diff = end.difference(start).inDays;
    return diff >= 0 ? diff + 1 : 1;
  }

  TimeOfDay _startTime = const TimeOfDay(hour: 10, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 18, minute: 0);

  double _totalAmount = 0;
  double _advanceReceived = 0;
  PaymentMethod _advanceMethod = PaymentMethod.upi;
  final _advanceRefController = TextEditingController();
  List<int>? _advanceProofBytes;
  String? _advanceProofFilename;

  static final _currency = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );

  final List<String> _eventTypes = [
    'Wedding',
    'Maternity',
    'Commercial',
    'Newborn',
    'Pre-wedding',
    'Portrait',
    'Fashion',
    'Event',
    'Others',
  ];

  IconData _getCategoryIcon(String type) {
    switch (type.toLowerCase()) {
      case 'wedding':
        return Icons.favorite_rounded;
      case 'pre-wedding':
        return Icons.photo_camera_front_rounded;
      case 'maternity':
        return Icons.child_care_rounded;
      case 'newborn':
        return Icons.baby_changing_station_rounded;
      case 'portrait':
        return Icons.portrait_rounded;
      case 'fashion':
        return Icons.style_rounded;
      case 'commercial':
        return Icons.business_center_rounded;
      case 'event':
        return Icons.celebration_rounded;
      default:
        return Icons.category_rounded;
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialClient != null) {
      _selectedClient = widget.initialClient;
      _clientController.text = widget.initialClient!.name;
      _phoneController.text = Validators.normalizePhone(widget.initialClient!.phone);
    }
    _totalAmountController.addListener(_onAmountChanged);
    _advanceController.addListener(_onAmountChanged);
    _clientController.addListener(_onClientNameChanged);
  }

  @override
  void dispose() {
    _totalAmountController.removeListener(_onAmountChanged);
    _advanceController.removeListener(_onAmountChanged);
    _clientController.removeListener(_onClientNameChanged);
    _nameController.dispose();
    _clientController.dispose();
    _phoneController.dispose();
    _locationController.dispose();
    _notesController.dispose();
    _totalAmountController.dispose();
    _advanceController.dispose();
    _advanceRefController.dispose();
    _customEventTypeController.dispose();
    for (final c in _receiptItemControllers) {
      c.dispose();
    }
    for (final f in _receiptItemFocusNodes) {
      f.dispose();
    }
    _scrollController.dispose();
    super.dispose();
  }

  void _onClientNameChanged() {
    final name = _clientController.text.trim();
    if (name.isNotEmpty) {
      final provider = context.read<EventsProvider>();
      final match = provider.clients.firstWhere(
        (c) => c.name.toLowerCase() == name.toLowerCase(),
        orElse: () => const Client(id: '', name: '', phone: '', email: ''),
      );
      if (match.id.isNotEmpty &&
          match.phone.isNotEmpty &&
          _phoneController.text.isEmpty) {
        _phoneController.text = Validators.normalizePhone(match.phone);
      }
    }
  }

  void _onAmountChanged() {
    setState(() {
      _totalAmount = double.tryParse(_totalAmountController.text.trim()) ?? 0;
      _advanceReceived = double.tryParse(_advanceController.text.trim()) ?? 0;
    });
  }

  void _addReceiptItemRow() {
    setState(() {
      _receiptItemControllers.add(TextEditingController());
      _receiptItemFocusNodes.add(FocusNode());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_receiptItemFocusNodes.isNotEmpty) {
        _receiptItemFocusNodes.last.requestFocus();
      }
    });
  }

  void _removeReceiptItemRow(int index) {
    if (_receiptItemControllers.length <= 1) return;
    setState(() {
      _receiptItemControllers[index].dispose();
      _receiptItemFocusNodes[index].dispose();
      _receiptItemControllers.removeAt(index);
      _receiptItemFocusNodes.removeAt(index);
    });
  }

  List<String> _getReceiptItems() {
    return _receiptItemControllers
        .map((c) => c.text.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  double get _remainingAmount =>
      (_totalAmount - _advanceReceived).clamp(0.0, double.infinity);

  void _checkConflicts() {
    if (!mounted) return;
    final allEvents = context.read<EventsProvider>().events;
    final datesToCheck = _dateMode == _DateMode.continuesAfter
        ? [_startDate, ..._continuationDates]
        : List.generate(
            _durationInDays,
            (i) => DateTime(_startDate.year, _startDate.month, _startDate.day).add(Duration(days: i)),
          );

    final conflicting = allEvents.where((e) {
      for (final day in datesToCheck) {
        if (e.isOccurringOn(day)) return true;
      }
      return false;
    }).toList();

    if (conflicting.isNotEmpty && mounted) {
      final names =
          conflicting.take(2).map((e) => '"${e.title}"').join(' & ');
      final extra = conflicting.length > 2
          ? ' +${conflicting.length - 2} more'
          : '';
      AppSnackBar.info(
        context,
        '$names$extra already booked on this date. Would you like to add another shoot on the same day?',
        duration: const Duration(seconds: 5),
        icon: Icons.event_busy_rounded,
      );
    }
  }

  Future<void> _pickStartDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 365 * 3)),
      helpText: 'SELECT SHOOT START DATE',
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme.copyWith(
              primary: context.accentColor,
              surface: context.cardBg,
              onSurface: context.textMain,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        final span = _endDate.difference(_startDate).inDays;
        _startDate = picked;
        if (_endDate.isBefore(_startDate)) {
          _endDate = _startDate;
        } else if (span > 0) {
          _endDate = _startDate.add(Duration(days: span));
        }
      });
      _checkConflicts();
    }
  }

  Future<void> _pickEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate.isBefore(_startDate) ? _startDate : _endDate,
      firstDate: _startDate,
      lastDate: _startDate.add(const Duration(days: 365 * 2)),
      helpText: 'SELECT SHOOT END DATE',
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme.copyWith(
              primary: context.accentColor,
              surface: context.cardBg,
              onSurface: context.textMain,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() => _endDate = picked);
      _checkConflicts();
    }
  }

  Future<void> _pickStartTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _startTime,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme.copyWith(
              primary: context.accentColor,
              surface: context.cardBg,
              onSurface: context.textMain,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() => _startTime = picked);
    }
  }

  Future<void> _pickEndTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _endTime,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme.copyWith(
              primary: context.accentColor,
              surface: context.cardBg,
              onSurface: context.textMain,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() => _endTime = picked);
    }
  }

  Future<void> _submit() async {
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) {
      HapticFeedback.heavyImpact();
      setState(() {
        _formValidationError = 'Please fix the highlighted required fields above.';
      });
      AppSnackBar.error(context, 'Please fill in the required fields.');
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0.0,
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }
    if (_dateMode == _DateMode.continuesAfter && _continuationDates.isEmpty) {
      AppSnackBar.info(context, 'Please add at least one continuation date');
      return;
    }
    setState(() => _formValidationError = null);
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);

    try {
      final startsAt = DateTime(
        _startDate.year,
        _startDate.month,
        _startDate.day,
        _startTime.hour,
        _startTime.minute,
      );
      // For continuesAfter mode, endsAt = startsAt (single-day first shoot).
      // The actual span is computed from additionalDates by effectiveEndsAt.
      // Storing the last continuation date as endsAt would cause the calendar
      // to render all gap days as a continuous range if additionalDates is lost.
      final endsAtBase = _dateMode == _DateMode.continuesAfter
          ? _startDate
          : _effectiveEndDate;
      final endsAt = DateTime(
        endsAtBase.year,
        endsAtBase.month,
        endsAtBase.day,
        _endTime.hour,
        _endTime.minute,
      );
      final formattedStartTime = _startTime.format(context);
      final formattedEndTime = _endTime.format(context);

      final payments = <PaymentRecord>[];
      if (_advanceReceived > 0) {
        payments.add(
          PaymentRecord(
            id: 'pay-${DateTime.now().millisecondsSinceEpoch}',
            title: 'Advance Received',
            amount: _advanceReceived,
            paidAt: DateTime.now(),
            method: _advanceMethod,
            reference: _advanceRefController.text.trim().isNotEmpty
                ? _advanceRefController.text.trim()
                : null,
          ),
        );
      }

      final provider = context.read<EventsProvider>();
      final submitUser = context.read<AuthProvider>().user;
      final studioLat = submitUser?.latitude;
      final studioLng = submitUser?.longitude;

      String matchedClientId = '';
      String clientName = '';

      if (_selectedClient != null) {
        matchedClientId = _selectedClient!.id;
        clientName = _selectedClient!.name;

        // If client was in 'information' stage, auto-promote to 'comingUp'
        if (_selectedClient!.status == ClientStatus.information) {
          final updated = _selectedClient!.copyWith(status: ClientStatus.comingUp);
          provider.updateClient(updated);
        }
      } else {
        clientName = _clientController.text.trim();
        final clientPhone = _phoneController.text.trim();

        final existing = provider.clients.firstWhere(
          (c) => c.name.toLowerCase() == clientName.toLowerCase(),
          orElse: () => const Client(id: '', name: '', phone: '', email: ''),
        );

        if (existing.id.isNotEmpty) {
          matchedClientId = existing.id;
          if (existing.status == ClientStatus.information) {
            provider.updateClient(existing.copyWith(status: ClientStatus.comingUp));
          }
        } else {
          final newClient = Client(
            id: 'cli-${DateTime.now().millisecondsSinceEpoch}',
            name: clientName,
            phone: clientPhone,
            email: '',
            status: ClientStatus.comingUp,
            createdAt: DateTime.now(),
          );
          final createdClient = await provider.addClient(newClient);
          matchedClientId = createdClient.id;
        }
      }

      final effectiveEventType =
          (_eventType == 'Others' &&
              _customEventTypeController.text.trim().isNotEmpty)
          ? _customEventTypeController.text.trim()
          : _eventType;



      final locText = _locationController.text.trim();
      double? lat = _eventLatitude;
      double? lng = _eventLongitude;
      if ((lat == null || lng == null) && locText.isNotEmpty) {
        try {
          final geocoded = await LocationSearchService().geocodeLocation(
            locText,
            latitude: studioLat,
            longitude: studioLng,
          );
          if (geocoded != null) {
            lat = geocoded.latitude;
            lng = geocoded.longitude;
          }
        } catch (_) {}
      }

      final newEvent = StudioEvent(
        id: 'evt-${DateTime.now().millisecondsSinceEpoch}',
        title: _nameController.text.trim(),
        eventType: effectiveEventType,
        clientId: matchedClientId,
        clientName: clientName,
        status: EventStatus.upcoming,
        location: locText.isEmpty ? 'Studio / On Location' : locText,
        latitude: lat,
        longitude: lng,
        startsAt: startsAt,
        endsAt: endsAt,
        additionalDates: _dateMode == _DateMode.continuesAfter
            ? List<DateTime>.from(_continuationDates)
            : const [],
        startTime: formattedStartTime,
        endTime: formattedEndTime,
        totalAmount: _totalAmount,
        payments: payments,
        notes: _notesController.text.trim(),
        receiptItems: _getReceiptItems(),
        deliverables: const [
          DeliverableTask(
            id: 't-1',
            title: 'Consultation & Moodboard',
            isCompleted: true,
          ),
          DeliverableTask(
            id: 't-2',
            title: 'Shoot Execution',
            isCompleted: false,
          ),
          DeliverableTask(
            id: 't-3',
            title: 'Backup & Selection',
            isCompleted: false,
          ),
          DeliverableTask(
            id: 't-4',
            title: 'Editing & Retouching',
            isCompleted: false,
          ),
          DeliverableTask(
            id: 't-5',
            title: 'Final Delivery',
            isCompleted: false,
          ),
        ],
      );

      await provider.addEvent(newEvent);
      var proofFailed = false;
      if (_advanceReceived > 0 &&
          _advanceProofBytes != null &&
          _advanceProofFilename != null) {
        final created = provider.events.firstWhere(
          (e) => e.title == newEvent.title,
          orElse: () => newEvent,
        );
        if (created.payments.isNotEmpty) {
          try {
            await provider.uploadPaymentProof(
              created.id,
              created.payments.first.id,
              _advanceProofBytes!,
              _advanceProofFilename!,
            );
          } catch (_) {
            proofFailed = true;
          }
        }
      }
      if (!mounted) return;
      final rootContext = Navigator.of(context, rootNavigator: true).context;
      Navigator.of(context).pop();

      if (!rootContext.mounted) return;
      if (proofFailed) {
        AppSnackBar.error(
          rootContext,
          'Event "${newEvent.title}" added, but advance proof upload failed.',
          duration: const Duration(seconds: 4),
        );
      } else {
        AppSnackBar.success(
          rootContext,
          'Event "${newEvent.title}" added to schedule.',
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.error(
          context,
          e is ApiException ? e.message : 'Could not create event. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Widget _buildEventCategoryDropdown(
    BuildContext context,
    Color accent,
    bool isDark,
    Color textMain,
    Color textMuted,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141926) : const Color(0xFFFAFBFD),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? const Color(0xFF2A3245) : const Color(0xFFE2E8F0),
          width: 1.4,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: ButtonTheme(
          alignedDropdown: true,
          child: DropdownButton<String>(
            value: _eventTypes.contains(_eventType) ? _eventType : _eventTypes.first,
            isExpanded: true,
            icon: Icon(Icons.keyboard_arrow_down_rounded, color: accent, size: 22),
            dropdownColor: isDark ? const Color(0xFF1A2035) : Colors.white,
            style: GoogleFonts.plusJakartaSans(
              color: textMain,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
            selectedItemBuilder: (ctx) => _eventTypes.map((type) {
              final icon = _getCategoryIcon(type);
              return Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: isDark ? 0.2 : 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(icon, size: 16, color: accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        context.tr(type),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: textMain,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
            items: _eventTypes.map((type) {
              final icon = _getCategoryIcon(type);
              final isSelected = _eventType == type;
              return DropdownMenuItem<String>(
                value: type,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? accent.withValues(alpha: 0.18)
                            : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        icon,
                        size: 16,
                        color: isSelected ? accent : textMuted,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        context.tr(type),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13.5,
                          fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                          color: isSelected ? accent : textMain,
                        ),
                      ),
                    ),
                    if (isSelected)
                      Icon(Icons.check_rounded, size: 18, color: accent),
                  ],
                ),
              );
            }).toList(),
            onChanged: (val) {
              if (val != null) {
                HapticFeedback.lightImpact();
                setState(() => _eventType = val);
              }
            },
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          ),
        ),
      ),
    );
  }

  // ── Date Mode Selector ────────────────────────────────────────────────────
  Widget _buildDateModeSelector(
    BuildContext context,
    Color accent,
    bool isDark,
    Color textMain,
    Color textMuted,
  ) {
    const modes = [
      (mode: _DateMode.singleDay, icon: Icons.today_rounded, label: 'Single Day'),
      (mode: _DateMode.dateRange, icon: Icons.date_range_rounded, label: 'Date Range'),
      (mode: _DateMode.continuesAfter, icon: Icons.replay_rounded, label: 'Continues After'),
    ];

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141926) : const Color(0xFFF3F4F8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFF2A3245) : const Color(0xFFE2E8F0),
          width: 1.2,
        ),
      ),
      padding: const EdgeInsets.all(4),
      child: Row(
        children: modes.map((entry) {
          final isSelected = _dateMode == entry.mode;
          return Expanded(
            child: GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _dateMode = entry.mode;
                  // Reset endDate when switching to singleDay
                  if (entry.mode == _DateMode.singleDay) {
                    _endDate = _startDate;
                  }
                });
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                decoration: BoxDecoration(
                  color: isSelected
                      ? accent.withValues(alpha: isDark ? 0.22 : 0.14)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: isSelected
                      ? Border.all(
                          color: accent.withValues(alpha: isDark ? 0.55 : 0.4),
                          width: 1.2,
                        )
                      : null,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      entry.icon,
                      size: 18,
                      color: isSelected ? accent : textMuted,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      entry.label,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 10.5,
                        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                        color: isSelected ? accent : textMuted,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  // ── Continues-After Multi-Session Section ─────────────────────────────────
  Widget _buildContinuesAfterSection(
    BuildContext context,
    Color accent,
    bool isDark,
    Color textMain,
    Color textMuted,
  ) {
    final totalSessions = 1 + _continuationDates.length;
    final allDatesFormatted = [_startDate, ..._continuationDates]
        .map((d) => DateFormat('d MMM').format(d))
        .join(', ');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141926) : const Color(0xFFFAFBFD),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.35 : 0.25),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.event_repeat_rounded, color: accent, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Continues After Initial Day',
                  style: GoogleFonts.plusJakartaSans(
                    color: textMain,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.2 : 0.1),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$totalSessions Sessions',
                  style: GoogleFonts.plusJakartaSans(
                    color: accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Select the exact days this shoot continues on (e.g. Day 1 on 3rd, continues on 5th, 8th, or 10th).',
            style: TextStyle(color: textMuted, fontSize: 11.5, height: 1.3),
          ),
          const SizedBox(height: 12),
          if (_continuationDates.isEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.08 : 0.05),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: accent.withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'No continuation dates added yet. Tap "+ Add Continuation Date" or use quick-add below.',
                      style: TextStyle(color: textMuted, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ),
          // Continuation dates list
          ..._continuationDates.asMap().entries.map((entry) {
            final idx = entry.key;
            final date = entry.value;
            final prevDate = idx == 0 ? _startDate : _continuationDates[idx - 1];
            final gapDays = date.difference(prevDate).inDays;
            final gapText = gapDays > 0
                ? '+$gapDays days after Session ${idx + 1}'
                : 'Same or next day';

            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1A2234) : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? const Color(0xFF2E3A52) : const Color(0xFFE2E8F0),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '${idx + 2}',
                      style: GoogleFonts.plusJakartaSans(
                        color: accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _pickContinuationDate(idx),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                DateFormat('EEEE, d MMM yyyy').format(date),
                                style: GoogleFonts.plusJakartaSans(
                                  color: textMain,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(Icons.edit_calendar_rounded, size: 13, color: accent),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            gapText,
                            style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
                    color: Colors.redAccent.withValues(alpha: 0.8),
                    tooltip: 'Remove date',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      setState(() {
                        _continuationDates.removeAt(idx);
                      });
                      _checkConflicts();
                    },
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
          // Action buttons: Add date or Quick gap presets
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: Text(
                    'Add Continuation Date',
                    style: GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: accent,
                    side: BorderSide(color: accent.withValues(alpha: 0.5)),
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () async {
                    HapticFeedback.lightImpact();
                    final lastDate = _continuationDates.isNotEmpty
                        ? _continuationDates.last
                        : _startDate;
                    final nextDefault = lastDate.add(const Duration(days: 2));
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: nextDefault,
                      firstDate: _startDate.add(const Duration(days: 1)),
                      lastDate: _startDate.add(const Duration(days: 365)),
                      helpText: 'SELECT CONTINUATION SHOOT DATE',
                    );
                    if (picked != null) {
                      setState(() {
                        _continuationDates.add(picked);
                        _continuationDates.sort();
                      });
                      _checkConflicts();
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Quick presets: +1d, +2d, +3d, +5d, +7d
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Text(
                'Quick add:',
                style: TextStyle(color: textMuted, fontSize: 11, fontWeight: FontWeight.w600),
              ),
              ...[2, 3, 5, 7].map((days) {
                return InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    final lastDate = _continuationDates.isNotEmpty
                        ? _continuationDates.last
                        : _startDate;
                    final newDate = lastDate.add(Duration(days: days));
                    setState(() {
                      _continuationDates.add(newDate);
                      _continuationDates.sort();
                    });
                    _checkConflicts();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: isDark ? 0.15 : 0.08),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: accent.withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      '+$days days',
                      style: GoogleFonts.plusJakartaSans(
                        color: accent,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
          const SizedBox(height: 10),
          // Schedule summary card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: isDark ? 0.12 : 0.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(Icons.calendar_month_rounded, size: 13, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Dates: $allDatesFormatted',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickContinuationDate(int index) async {
    final current = _continuationDates[index];
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: _startDate.add(const Duration(days: 1)),
      lastDate: _startDate.add(const Duration(days: 365)),
      helpText: 'EDIT CONTINUATION SHOOT DATE',
    );
    if (picked != null) {
      setState(() {
        _continuationDates[index] = picked;
        _continuationDates.sort();
      });
      _checkConflicts();
    }
  }

  @override
  Widget build(BuildContext context) {
    final textMain = context.textMain;
    final textMuted = context.textMuted;
    final accent = context.accentColor;
    final isDark = context.isDark;

    AuthProvider? auth;
    try {
      auth = context.watch<AuthProvider>();
    } catch (_) {
      auth = null;
    }
    final currentUser = auth?.user;
    final studioLat = currentUser?.latitude;
    final studioLng = currentUser?.longitude;
    final studioName = (currentUser?.studioName.trim().isNotEmpty == true)
        ? currentUser!.studioName.trim()
        : ((currentUser?.city.trim().isNotEmpty == true)
            ? currentUser!.city.trim()
            : 'Studio');

    double? distanceKm;
    if (studioLat != null &&
        studioLng != null &&
        _eventLatitude != null &&
        _eventLongitude != null &&
        !studioLat.isNaN &&
        !studioLng.isNaN &&
        !_eventLatitude!.isNaN &&
        !_eventLongitude!.isNaN) {
      distanceKm = GeoDistanceUtils.calculateHaversineKm(
        studioLat,
        studioLng,
        _eventLatitude!,
        _eventLongitude!,
      );
    }

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          height: MediaQuery.of(context).size.height * 0.88,
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xF5121622) : const Color(0xF8FFFFFF),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(
              color: AppColors.sky.withValues(alpha: isDark ? 0.28 : 0.18),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.65 : 0.18),
                blurRadius: 36,
                offset: const Offset(0, -8),
              ),
              BoxShadow(
                color: AppColors.sky.withValues(alpha: isDark ? 0.12 : 0.06),
                blurRadius: 20,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: Column(
        children: [
          // Drag handle
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 12, bottom: 8),
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: textMuted.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr('Create New Event'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          color: textMain,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Record shoot details & package financials',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textMuted, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: textMuted),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          Divider(color: context.cardBorder.withValues(alpha: 0.3), height: 1),
          Expanded(
            child: Form(
              key: _formKey,
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                children: [
                  // SECTION 1: Event Information
                  _buildSectionHeader(context, 'Event Information'),
                  const SizedBox(height: 12),
                  StudioTextField(
                    label: 'Event Name',
                    controller: _nameController,
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Please enter an event name';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),
                  Text(
                    context.tr('Event Category'),
                    style: TextStyle(
                      color: textMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.3,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _buildEventCategoryDropdown(context, accent, isDark, textMain, textMuted),
                  if (_eventType == 'Others') ...[
                    const SizedBox(height: 10),
                    StudioTextField(
                      label: 'Specify Event Type *',
                      controller: _customEventTypeController,
                      validator: (val) {
                        if (_eventType == 'Others' &&
                            (val == null || val.trim().isEmpty)) {
                          return 'Please specify the event type';
                        }
                        return null;
                      },
                    ),
                  ],
                  const SizedBox(height: 18),
                  // Client Assignment Section
                  _buildSectionHeader(context, 'Client Assignment'),
                  const SizedBox(height: 12),
                  if (_selectedClient != null) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: isDark ? 0.12 : 0.08),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: accent.withValues(alpha: isDark ? 0.35 : 0.25),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  accent.withValues(alpha: 0.4),
                                  context.cardBorder,
                                ],
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              _selectedClient!.name.isNotEmpty
                                  ? _selectedClient!.name[0].toUpperCase()
                                  : 'C',
                              style: TextStyle(
                                color: textMain,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _selectedClient!.name,
                                        style: TextStyle(
                                          color: textMain,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    _buildStatusPill(_selectedClient!.status, isDark),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _selectedClient!.phone,
                                  style: TextStyle(
                                    color: textMuted,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () => _openClientPicker(context),
                            child: const Text('Change'),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    OutlinedButton.icon(
                      icon: const Icon(Icons.person_search_rounded, size: 18),
                      label: const Text('Select Existing Client Profile'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () => _openClientPicker(context),
                    ),
                    const SizedBox(height: 12),
                    StudioTextField(
                      label: 'Client Name *',
                      controller: _clientController,
                      validator: (val) {
                        if (val == null || val.trim().isEmpty) {
                          return 'Please enter the client name';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    StudioTextField(
                      label: 'Client Phone Number *',
                      controller: _phoneController,
                      keyboardType: TextInputType.phone,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(10),
                      ],
                      validator: Validators.phone,
                    ),
                  ],
                  const SizedBox(height: 14),
                  // Shoot Schedule Header with Multi-Day Indicator
                  Row(
                    children: [
                      Text(
                        context.tr('Shoot Schedule'),
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: context.accentColor.withValues(alpha: _durationInDays > 1 ? 0.18 : 0.09),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: context.accentColor.withValues(alpha: _durationInDays > 1 ? 0.45 : 0.22),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _dateMode == _DateMode.continuesAfter
                                  ? Icons.replay_rounded
                                  : _durationInDays > 1 ? Icons.date_range_rounded : Icons.today_rounded,
                              size: 13,
                              color: context.accentColor,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _dateMode == _DateMode.continuesAfter
                                  ? '${_continuationDates.length + 1} Sessions'
                                  : _durationInDays == 1
                                      ? '1 Day Shoot'
                                      : '$_durationInDays Days Shoot',
                              style: TextStyle(
                                color: context.accentColor,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // ── Date Mode Selector ──────────────────────────────────
                  _buildDateModeSelector(context, accent, isDark, textMain, textMuted),
                  const SizedBox(height: 10),
                  // ── Date Pickers (conditional on mode) ─────────────────
                  if (_dateMode == _DateMode.singleDay) ...[
                    _buildPickerTile(
                      context,
                      icon: Icons.calendar_today_rounded,
                      title: context.tr('Shoot Date'),
                      value: DateFormat('d MMM yyyy').format(_startDate),
                      onTap: _pickStartDate,
                    ),
                  ] else if (_dateMode == _DateMode.dateRange) ...[
                    Row(
                      children: [
                        Expanded(
                          child: _buildPickerTile(
                            context,
                            icon: Icons.calendar_today_rounded,
                            title: context.tr('Start Date'),
                            value: DateFormat('d MMM yyyy').format(_startDate),
                            onTap: _pickStartDate,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _buildPickerTile(
                            context,
                            icon: Icons.event_available_rounded,
                            title: context.tr('End Date'),
                            value: DateFormat('d MMM yyyy').format(_effectiveEndDate),
                            onTap: _pickEndDate,
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    // continuesAfter mode
                    _buildPickerTile(
                      context,
                      icon: Icons.calendar_today_rounded,
                      title: context.tr('Initial Shoot Date'),
                      value: DateFormat('d MMM yyyy').format(_startDate),
                      onTap: _pickStartDate,
                    ),
                    const SizedBox(height: 10),
                    _buildContinuesAfterSection(context, accent, isDark, textMain, textMuted),
                  ],
                  const SizedBox(height: 10),
                  // Row 2: Daily Start Time & Daily End Time
                  Row(
                    children: [
                      Expanded(
                        child: _buildPickerTile(
                          context,
                          icon: Icons.access_time_rounded,
                          title: context.tr('Start Time'),
                          value: _startTime.format(context),
                          onTap: _pickStartTime,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildPickerTile(
                          context,
                          icon: Icons.access_time_filled_rounded,
                          title: context.tr('End Time'),
                          value: _endTime.format(context),
                          onTap: _pickEndTime,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  LocationSearchField(
                    label: 'Location / Venue',
                    controller: _locationController,
                    hint: 'Search venue (e.g. Taj Falaknuma Palace)...',
                    initialLatitude: _eventLatitude,
                    initialLongitude: _eventLongitude,
                    referenceLatitude: studioLat,
                    referenceLongitude: studioLng,
                    referenceLabel: studioName,
                    onLocationSelected: (place) {
                      setState(() {
                        _eventLatitude = place.latitude;
                        _eventLongitude = place.longitude;
                      });
                    },
                    onCoordinatesCleared: () {
                      setState(() {
                        _eventLatitude = null;
                        _eventLongitude = null;
                      });
                    },
                  ),
                  if (_eventLatitude != null && _eventLongitude != null)
                    _buildLocationDistanceCard(
                      context,
                      distanceKm: distanceKm,
                      studioName: studioName,
                      hasStudioCoords: studioLat != null && studioLng != null,
                    )
                  else if (studioLat != null && studioLng != null) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () {
                            HapticFeedback.lightImpact();
                            final addr = currentUser!.address.trim();
                            _locationController.text = addr.isNotEmpty
                                ? '${currentUser.studioName}, $addr'
                                : (currentUser.studioName.isNotEmpty
                                    ? currentUser.studioName
                                    : 'Studio / In-House');
                            setState(() {
                              _eventLatitude = studioLat;
                              _eventLongitude = studioLng;
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: context.cardBg,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: context.accentColor.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.home_work_outlined,
                                  size: 13,
                                  color: context.accentColor,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'Shoot at Studio (0 km)',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: context.accentColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  StudioTextField(
                    label: 'Notes / Special Requests',
                    controller: _notesController,
                  ),
                  const SizedBox(height: 24),

                  // SECTION: Deliverables (for Receipt)
                  _buildDeliverablesSectionForReceipt(context, accent, textMain, textMuted),
                  const SizedBox(height: 24),

                  // SECTION 2: Financial Information
                  _buildSectionHeader(context, 'Financial Information'),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: StudioTextField(
                          label: 'Total Package (₹)',
                          controller: _totalAmountController,
                          keyboardType: TextInputType.number,
                          validator: (val) {
                            if (val == null || val.trim().isEmpty) {
                              return 'Enter total package amount';
                            }
                            if (double.tryParse(val.trim()) == null) {
                              return 'Invalid amount';
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: StudioTextField(
                          label: 'Advance Received (₹)',
                          controller: _advanceController,
                          keyboardType: TextInputType.number,
                        ),
                      ),
                    ],
                  ),
                  _buildAdvancePaymentOptions(context),
                  const SizedBox(height: 16),

                  // Automated Remaining Calculation Card
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: context.cardBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: _remainingAmount > 0
                            ? accent.withValues(alpha: 0.6)
                            : accent.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Balance',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: textMuted,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _currency.format(_remainingAmount),
                            style: TextStyle(
                              color: accent,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  if (_formValidationError != null) ...[
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutCubic,
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline_rounded,
                              color: Color(0xFFEF4444), size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _formValidationError!,
                              style: const TextStyle(
                                color: Color(0xFFEF4444),
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              if (_scrollController.hasClients) {
                                _scrollController.animateTo(
                                  0.0,
                                  duration: const Duration(milliseconds: 380),
                                  curve: Curves.easeOutCubic,
                                );
                              }
                            },
                            child: const Text('View',
                                style: TextStyle(
                                    color: Color(0xFFEF4444),
                                    fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Save Button
                  StudioButton(
                    label: 'Create Event',
                    onPressed: _isSubmitting ? null : _submit,
                    isLoading: _isSubmitting,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  ),
);
  }

  Widget _buildLocationDistanceCard(
    BuildContext context, {
    required double? distanceKm,
    required String studioName,
    required bool hasStudioCoords,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasCoords = _eventLatitude != null && _eventLongitude != null;
    if (!hasCoords && _locationController.text.trim().isEmpty) {
      return const SizedBox.shrink();
    }

    String tierLabel;
    Color tierColor;
    IconData tierIcon;
    String estTime;

    if (distanceKm != null) {
      if (distanceKm < 0.05) {
        tierLabel = 'At Studio';
        tierColor = AppColors.pastelMint;
        tierIcon = Icons.home_work_rounded;
        estTime = 'Zero travel required';
      } else if (distanceKm < 1.0) {
        tierLabel = 'Very Close (< 1 km)';
        tierColor = AppColors.pastelMint;
        tierIcon = Icons.directions_walk_rounded;
        estTime = '~2–5 mins travel';
      } else if (distanceKm < 2.5) {
        tierLabel = 'Same Locality (< 2.5 km)';
        tierColor = AppColors.pastelMint;
        tierIcon = Icons.directions_walk_rounded;
        estTime = '~5–10 mins travel';
      } else if (distanceKm < 25.0) {
        tierLabel = 'Local Coverage (< 25 km)';
        tierColor = AppColors.sky;
        tierIcon = Icons.directions_car_rounded;
        estTime = '~${(distanceKm * 2.2).clamp(10, 60).round()} mins drive';
      } else if (distanceKm < 60.0) {
        tierLabel = 'Extended Metro (< 60 km)';
        tierColor = Colors.orangeAccent;
        tierIcon = Icons.commute_rounded;
        estTime = '~${(distanceKm * 1.8).clamp(30, 120).round()} mins drive';
      } else {
        tierLabel = 'Outstation Shoot (> 60 km)';
        tierColor = Colors.purpleAccent;
        tierIcon = Icons.flight_takeoff_rounded;
        estTime = 'Outstation travel charges apply';
      }
    } else {
      tierLabel = hasCoords ? 'Location Locked' : 'Custom Location';
      tierColor = AppColors.sky;
      tierIcon = Icons.place_rounded;
      estTime = '';
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: (distanceKm != null && distanceKm < 25
                  ? AppColors.pastelMint
                  : AppColors.sky)
              .withValues(alpha: isDark ? 0.35 : 0.4),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: tierColor.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(tierIcon, size: 18, color: tierColor),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (distanceKm != null) ...[
                      Row(
                        children: [
                          Text(
                            distanceKm < 0.05
                                ? 'In-Studio Shoot'
                                : distanceKm < 1.0
                                    ? '${(distanceKm * 1000).round()} m'
                                    : '${distanceKm.toStringAsFixed(1)} km',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: context.textMain,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: tierColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              tierLabel,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: tierColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        distanceKm < 0.05 ? 'Location matches your studio coordinates'
                            : 'Distance from $studioName • $estTime',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11.5,
                          color: context.textMuted,
                        ),
                      ),
                    ] else if (!hasStudioCoords) ...[
                      Text(
                        'Coordinates Locked',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: context.textMain,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Set your Studio address in Profile to calculate distance from studio.',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11.5,
                          color: context.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (!hasStudioCoords)
                TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            const ProfileScreen(initialEditing: true),
                      ),
                    );
                  },
                  child: Text(
                    'Set Studio',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.sky,
                    ),
                  ),
                ),
            ],
          ),
          if (hasCoords) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: (isDark ? Colors.black : Colors.grey.shade100)
                    .withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.check_circle_outline_rounded,
                    size: 13,
                    color: AppColors.pastelMint,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Location linked • Auto-synced for nearby photographer calculations',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 10.5,
                        color: context.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title) {
    return Row(
      children: [
        Text(
          title,
          style: GoogleFonts.plusJakartaSans(
            color: context.textMain,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Divider(
            color: context.cardBorder.withValues(alpha: 0.3),
            thickness: 0.8,
          ),
        ),
      ],
    );
  }

  Widget _buildPickerTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String value,
    required VoidCallback onTap,
  }) {
    final accent = context.accentColor;
    final textMain = context.textMain;
    final textMuted = context.textMuted;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: context.cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.cardBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: accent, size: 14),
                const SizedBox(width: 4),
                Text(title, style: TextStyle(color: textMuted, fontSize: 11)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                color: textMain,
                fontWeight: FontWeight.w600,
                fontSize: 12,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  void _openClientPicker(BuildContext context) {
    final provider = context.read<EventsProvider>();
    final clients = provider.clients;
    final isDark = context.isDark;
    final textMain = context.textMain;
    final textMuted = context.textMuted;
    final accent = context.accentColor;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (pickerContext) {
        String query = '';
        return StatefulBuilder(
          builder: (pickerContext, setModalState) {
            final filtered = query.trim().isEmpty
                ? clients
                : clients.where((c) {
                    final q = query.toLowerCase();
                    return c.name.toLowerCase().contains(q) ||
                        c.phone.contains(q);
                  }).toList();

            return Container(
              height: MediaQuery.of(context).size.height * 0.7,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF16161E) : Colors.white,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: Column(
                children: [
                  Center(
                    child: Container(
                      margin: const EdgeInsets.only(top: 12, bottom: 8),
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: textMuted.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Select Client for Event',
                            style: GoogleFonts.plusJakartaSans(
                              color: textMain,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close_rounded, color: textMuted),
                          onPressed: () => Navigator.of(pickerContext).pop(),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: TextField(
                      inputFormatters: const [TitleCaseTextFormatter()],
                      textCapitalization: TextCapitalization.words,
                      autofocus: false,
                      onChanged: (val) => setModalState(() => query = val),
                      decoration: InputDecoration(
                        hintText: 'Search by client name or phone...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: context.innerBg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(28),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              query.isEmpty
                                  ? 'No clients found'
                                  : 'No clients match "$query"',
                              style: TextStyle(color: textMuted),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 8),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) {
                              final client = filtered[index];
                              final clientEvents =
                                  provider.getEventsForClient(client.id,
                                      clientName: client.name);
                              final eventCount = clientEvents.length;

                              return InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: () {
                                  setState(() {
                                    _selectedClient = client;
                                    _clientController.text = client.name;
                                    _phoneController.text = Validators.normalizePhone(client.phone);
                                  });
                                  Navigator.of(pickerContext).pop();
                                },
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: context.innerBg,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: context.cardBorder
                                          .withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 20,
                                        backgroundColor:
                                            accent.withValues(alpha: 0.2),
                                        child: Text(
                                          client.name.isNotEmpty
                                              ? client.name[0].toUpperCase()
                                              : 'C',
                                          style: TextStyle(
                                            color: accent,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    client.name,
                                                    style: TextStyle(
                                                      color: textMain,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      fontSize: 14,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                _buildStatusPill(
                                                    client.status, isDark),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              '${client.phone} • $eventCount ${eventCount == 1 ? 'event' : 'events'}',
                                              style: TextStyle(
                                                color: textMuted,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.person_add_rounded, size: 18),
                      label: const Text('Add as New Client Instead'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () {
                        setState(() {
                          _selectedClient = null;
                        });
                        Navigator.of(pickerContext).pop();
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildStatusPill(ClientStatus status, bool isDark) {
    Color bg;
    Color fg;
    String label = status.label;

    switch (status) {
      case ClientStatus.information:
        bg = const Color(0xFFFBBF24).withValues(alpha: isDark ? 0.22 : 0.14);
        fg = isDark ? const Color(0xFFFDE68A) : const Color(0xFFB45309);
        break;
      case ClientStatus.comingUp:
        bg = AppColors.sky.withValues(alpha: isDark ? 0.22 : 0.14);
        fg = isDark ? const Color(0xFFC7D2FE) : AppColors.skyDeep;
        break;
      case ClientStatus.completed:
        bg = const Color(0xFF34D399).withValues(alpha: isDark ? 0.22 : 0.14);
        fg = isDark ? const Color(0xFFA7F3D0) : const Color(0xFF047857);
        break;
      case ClientStatus.notResponded:
        bg = const Color(0xFF64748B).withValues(alpha: isDark ? 0.22 : 0.14);
        fg = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569);
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _buildAdvancePaymentOptions(BuildContext context) {
    if (_advanceReceived <= 0) return const SizedBox.shrink();

    final textMain = context.textMain;
    final textMuted = context.textMuted;
    final accent = context.accentColor;

    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.innerBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.payment_rounded, size: 16, color: accent),
              const SizedBox(width: 6),
              Text(
                'Advance Payment Method',
                style: TextStyle(
                  color: textMain,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: PaymentMethod.values.map((method) {
                final isSelected = _advanceMethod == method;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    avatar: Icon(
                      method.icon,
                      size: 13,
                      color: isSelected
                          ? (context.isDark ? AppColors.ink : Colors.white)
                          : textMuted,
                    ),
                    label: Text(
                      method.label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                        color: isSelected
                            ? (context.isDark ? AppColors.ink : Colors.white)
                            : textMain,
                      ),
                    ),
                    selected: isSelected,
                    selectedColor: accent,
                    backgroundColor: context.cardBg,
                    onSelected: (selected) {
                      if (selected) {
                        setState(() => _advanceMethod = method);
                      }
                    },
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          StudioTextField(
            label: 'Reference / Txn ID (Optional)',
            controller: _advanceRefController,
          ),
          const SizedBox(height: 12),
          // Proof attachment - compact
          if (_advanceProofBytes != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: context.cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: accent.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      Uint8List.fromList(_advanceProofBytes!),
                      width: 38,
                      height: 38,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _advanceProofFilename ?? 'Advance Proof',
                          style: TextStyle(
                            color: textMain,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Proof attached',
                          style: TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18, color: Colors.redAccent),
                    onPressed: () {
                      setState(() {
                        _advanceProofBytes = null;
                        _advanceProofFilename = null;
                      });
                    },
                  ),
                ],
              ),
            ),
          ] else ...[
            OutlinedButton.icon(
              onPressed: _pickAdvanceProof,
              icon: Icon(Icons.attachment_rounded, size: 16, color: accent),
              label: Text(
                'Attach Advance Payment Proof (Optional)',
                style: TextStyle(fontSize: 12, color: accent, fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: accent.withValues(alpha: 0.35)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickAdvanceProof() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.cardBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Attach Payment Proof',
                style: TextStyle(
                  color: sheetContext.textMain,
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: Icon(Icons.photo_library_outlined, color: sheetContext.accentColor),
                title: Text('Gallery', style: TextStyle(color: sheetContext.textMain)),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  final picked = await AppImagePicker.pickImage(
                    context,
                    source: ImageSource.gallery,
                    imageQuality: 85,
                  );
                  if (picked != null && mounted) {
                    final bytes = await picked.readAsBytes();
                    setState(() {
                      _advanceProofBytes = bytes;
                      _advanceProofFilename = picked.name;
                    });
                  }
                },
              ),
              ListTile(
                leading: Icon(Icons.camera_alt_outlined, color: sheetContext.accentColor),
                title: Text('Camera', style: TextStyle(color: sheetContext.textMain)),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  final picked = await AppImagePicker.pickImage(
                    context,
                    source: ImageSource.camera,
                    imageQuality: 85,
                  );
                  if (picked != null && mounted) {
                    final bytes = await picked.readAsBytes();
                    setState(() {
                      _advanceProofBytes = bytes;
                      _advanceProofFilename = picked.name;
                    });
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
  Widget _buildDeliverablesSectionForReceipt(
    BuildContext context,
    Color accent,
    Color textMain,
    Color textMuted,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Deliverables (for Receipt)',
                    style: GoogleFonts.plusJakartaSans(
                      color: textMain,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'These items appear on the auto-generated receipt.',
                    style: TextStyle(color: textMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Add deliverable row',
              onPressed: _addReceiptItemRow,
              style: IconButton.styleFrom(
                backgroundColor: accent.withValues(alpha: 0.12),
                foregroundColor: accent,
              ),
              icon: const Icon(Icons.add_rounded, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ...List.generate(_receiptItemControllers.length, (index) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: TextFormField(
                    inputFormatters: const [TitleCaseTextFormatter()],
                    textCapitalization: TextCapitalization.words,
                    controller: _receiptItemControllers[index],
                    focusNode: _receiptItemFocusNodes[index],
                    textInputAction: TextInputAction.next,
                    onFieldSubmitted: (_) => _addReceiptItemRow(),
                    style: TextStyle(color: textMain),
                    decoration: InputDecoration(
                      hintText: index == 0
                          ? 'e.g. Photography, Videography…'
                          : 'Another deliverable…',
                      hintStyle: TextStyle(
                        color: textMuted.withValues(alpha: 0.5),
                        fontSize: 14,
                      ),
                      prefixIcon: Icon(
                        Icons.fiber_manual_record_rounded,
                        size: 10,
                        color: accent,
                      ),
                      filled: true,
                      fillColor: context.cardBg,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: context.cardBorder),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: context.cardBorder),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            BorderSide(color: accent, width: 1.5),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                    ),
                  ),
                ),
                if (_receiptItemControllers.length > 1) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Remove',
                    onPressed: () => _removeReceiptItemRow(index),
                    icon: Icon(
                      Icons.remove_circle_outline_rounded,
                      color: textMuted.withValues(alpha: 0.6),
                      size: 22,
                    ),
                  ),
                ],
              ],
            ),
          );
        }),
      ],
    );
  }

}
