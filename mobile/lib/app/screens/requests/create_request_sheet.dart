import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/photographer_request.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_provider.dart';
import '../../services/location_search_service.dart';
import '../../services/photographer_request_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/app_snackbar.dart';
import '../../widgets/location_search_field.dart';
import '../../utils/title_case_formatter.dart';

class CreateRequestSheet extends StatefulWidget {
  const CreateRequestSheet({
    super.key,
    this.requestService,
    this.initialLocation,
    this.existingRequest,
  });

  final PhotographerRequestService? requestService;
  final RequestLocation? initialLocation;
  final PhotographerRequest? existingRequest;

  static Future<PhotographerRequest?> show(
    BuildContext context, {
    PhotographerRequestService? requestService,
    RequestLocation? initialLocation,
    PhotographerRequest? existingRequest,
  }) {
    return showModalBottomSheet<PhotographerRequest>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.65),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => CreateRequestSheet(
        requestService: requestService,
        initialLocation: initialLocation,
        existingRequest: existingRequest,
      ),
    );
  }

  @override
  State<CreateRequestSheet> createState() => _CreateRequestSheetState();
}

class _CreateRequestSheetState extends State<CreateRequestSheet> {
  late final PhotographerRequestService _requestService;
  final _formKey = GlobalKey<FormState>();

  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _budgetController = TextEditingController();
  final _locationController = TextEditingController();
  final _customRequirementController = TextEditingController();

  DateTime? _selectedDate;
  TimeOfDay? _selectedTime;
  RequestLocation? _selectedLocation;
  final Set<String> _selectedRequirements = {};
  bool _isSubmitting = false;

  static const List<String> _suggestedRequirements = [
    'Drone Operator',
    'LED Screens',
    'Candid Photography',
    'Traditional Video',
    'Cinematography',
    'Gimbal Operator',
    'Album Designer',
    'Crane / Jimmy Jib',
    'Live Streaming',
    'Helicam',
    'Photobooth',
  ];

  bool get _isEditing => widget.existingRequest != null;

  @override
  void initState() {
    super.initState();
    _requestService = widget.requestService ?? PhotographerRequestService();

    final req = widget.existingRequest;
    if (req != null) {
      _titleController.text = req.title;
      _descriptionController.text = req.description;
      _budgetController.text = req.budget;
      _selectedLocation = req.location;
      _locationController.text = req.location.displayName.isNotEmpty
          ? req.location.displayName
          : req.location.name;
      _selectedDate = DateTime.tryParse(req.eventDate);
      if (req.eventTime.isNotEmpty) {
        final parts = req.eventTime.split(':');
        if (parts.length >= 2) {
          final h = int.tryParse(parts[0]);
          final m = int.tryParse(parts[1]);
          if (h != null && m != null) {
            _selectedTime = TimeOfDay(hour: h, minute: m);
          }
        }
      }
      _selectedRequirements.addAll(req.requirements);
    } else if (widget.initialLocation != null) {
      _selectedLocation = widget.initialLocation;
      _locationController.text = widget.initialLocation!.displayName.isNotEmpty
          ? widget.initialLocation!.displayName
          : widget.initialLocation!.name;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _budgetController.dispose();
    _locationController.dispose();
    _customRequirementController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365 * 2)),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (picked != null) {
      setState(() => _selectedTime = picked);
    }
  }

  void _onLocationSelected(PlaceLocation place) {
    setState(() {
      _selectedLocation = RequestLocation(
        name: place.name.isNotEmpty ? place.name : place.displayName,
        displayName: place.displayName,
        latitude: place.latitude,
        longitude: place.longitude,
        placeId: place.placeId ?? '',
        city: place.city,
        district: place.district,
        state: place.state,
        country: place.country ?? 'India',
      );
      _locationController.text = place.displayName;
    });
  }

  void _addCustomRequirement() {
    final text = _customRequirementController.text.trim();
    if (text.isNotEmpty) {
      setState(() {
        _selectedRequirements.add(text);
        _customRequirementController.clear();
      });
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedLocation == null) {
      AppSnackBar.info(context, 'Please select a location for your request');
      return;
    }
    if (_selectedDate == null) {
      AppSnackBar.info(context, 'Please select the event date');
      return;
    }

    final auth = context.read<AuthProvider>();
    final token = auth.token;
    if (token == null || token.isEmpty) {
      AppSnackBar.error(context, 'You must be signed in to create a request');
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final formattedDate = DateFormat('yyyy-MM-dd').format(_selectedDate!);
      final formattedTime = _selectedTime != null
          ? '${_selectedTime!.hour.toString().padLeft(2, '0')}:${_selectedTime!.minute.toString().padLeft(2, '0')}'
          : '';

      if (_isEditing) {
        final updated = await _requestService.updateRequest(
          token: token,
          requestId: widget.existingRequest!.id,
          title: _titleController.text.trim(),
          description: _descriptionController.text.trim(),
          eventDate: formattedDate,
          eventTime: formattedTime,
          budget: _budgetController.text.trim(),
          location: _selectedLocation!,
          requirements: _selectedRequirements.toList(),
        );

        if (mounted) {
          AppSnackBar.success(context, 'Request updated successfully!');
          Navigator.of(context).pop(updated);
        }
        return;
      }

      final created = await _requestService.createRequest(
        token: token,
        title: _titleController.text.trim(),
        description: _descriptionController.text.trim(),
        eventDate: formattedDate,
        eventTime: formattedTime,
        budget: _budgetController.text.trim(),
        location: _selectedLocation!,
        requirements: _selectedRequirements.toList(),
      );

      if (mounted) {
        final matches = created.matchingPhotographers;
        if (matches.isNotEmpty) {
          final chat = context.read<ChatProvider?>();
          if (chat != null && chat.currentUserId != null) {
            await chat.broadcastRequestToPhotographers(
              request: created,
              photographers: matches,
            );
          }
        }

        if (!mounted) return;

        final locName = created.location.displayName.isNotEmpty
            ? created.location.displayName
            : created.location.name;

        AppSnackBar.success(
          context,
          matches.isNotEmpty
              ? 'Request published & sent to ${matches.length} photographer(s) in $locName!'
              : 'Request published to nearby photographers!',
        );
        Navigator.of(context).pop(created);
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.error(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.9,
      ),
      padding: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: isDark ? AppColors.glassSheetDark : AppColors.lightSheet,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: isDark ? AppColors.glassBorderDark : Colors.black12,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drag handle
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 12, bottom: 8),
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.sky.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    _isEditing ? Icons.edit_note_rounded : Icons.campaign_rounded,
                    color: AppColors.sky,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isEditing ? 'Edit Requirement' : 'Post Requirement',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: isDark ? AppColors.paper : AppColors.lightTextMain,
                        ),
                      ),
                      Text(
                        _isEditing
                            ? 'Update your shoot specifications & gear needed'
                            : 'Match with nearby available photographers & gear',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: isDark ? AppColors.muted : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Form Body
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Title
                    Text(
                      'Request Title *',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isDark ? AppColors.paper : AppColors.lightTextMain,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextFormField(
                      inputFormatters: const [TitleCaseTextFormatter()],
                      textCapitalization: TextCapitalization.words,
                      controller: _titleController,
                      decoration: InputDecoration(
                        hintText: 'e.g. Need 2 Drone Operators & LED screen',
                        filled: true,
                        fillColor: isDark ? AppColors.glassCardDark : Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: isDark ? AppColors.glassBorderDark : Colors.black12,
                          ),
                        ),
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return 'Title is required';
                        if (v.trim().length < 5) return 'Title must be at least 5 characters';
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),

                    // Location Autocomplete Field
                    LocationSearchField(
                      label: 'Event Location *',
                      controller: _locationController,
                      hint: 'Search venue, locality, city, landmark...',
                      onLocationSelected: _onLocationSelected,
                      validator: (v) => _selectedLocation == null
                          ? 'Please select a valid location'
                          : null,
                    ),
                    const SizedBox(height: 16),

                    // Date & Time Row
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Event Date *',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                ),
                              ),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: _pickDate,
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                  decoration: BoxDecoration(
                                    color: isDark ? AppColors.glassCardDark : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isDark ? AppColors.glassBorderDark : Colors.black12,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.calendar_today_rounded, size: 18, color: AppColors.sky),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          _selectedDate != null
                                              ? DateFormat('dd MMM yyyy').format(_selectedDate!)
                                              : 'Select Date',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 14,
                                            color: _selectedDate != null
                                                ? (isDark ? AppColors.paper : AppColors.lightTextMain)
                                                : (isDark ? AppColors.muted : Colors.black38),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Time (Optional)',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                ),
                              ),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: _pickTime,
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                  decoration: BoxDecoration(
                                    color: isDark ? AppColors.glassCardDark : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isDark ? AppColors.glassBorderDark : Colors.black12,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.access_time_rounded, size: 18, color: AppColors.sky),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          _selectedTime != null
                                              ? _selectedTime!.format(context)
                                              : 'Select Time',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 14,
                                            color: _selectedTime != null
                                                ? (isDark ? AppColors.paper : AppColors.lightTextMain)
                                                : (isDark ? AppColors.muted : Colors.black38),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Budget (Optional)
                    Text(
                      'Estimated Budget (Optional)',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isDark ? AppColors.paper : AppColors.lightTextMain,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextFormField(
                      inputFormatters: const [TitleCaseTextFormatter()],
                      textCapitalization: TextCapitalization.words,
                      controller: _budgetController,
                      decoration: InputDecoration(
                        hintText: 'e.g. ₹15,000 or Negotiable',
                        prefixIcon: const Icon(Icons.currency_rupee_rounded, size: 18),
                        filled: true,
                        fillColor: isDark ? AppColors.glassCardDark : Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: isDark ? AppColors.glassBorderDark : Colors.black12,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Requirements Chips
                    Text(
                      'Equipment & Services Needed',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isDark ? AppColors.paper : AppColors.lightTextMain,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _suggestedRequirements.map((req) {
                        final isSelected = _selectedRequirements.contains(req);
                        return FilterChip(
                          selected: isSelected,
                          label: Text(req),
                          labelStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                            color: isSelected
                                ? Colors.white
                                : (isDark ? AppColors.paper : AppColors.lightTextMain),
                          ),
                          selectedColor: AppColors.sky,
                          backgroundColor: isDark ? AppColors.glassCardDark : AppColors.skyLight,
                          checkmarkColor: Colors.white,
                          onSelected: (val) {
                            setState(() {
                              if (val) {
                                _selectedRequirements.add(req);
                              } else {
                                _selectedRequirements.remove(req);
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),

                    // Custom requirement input
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            inputFormatters: const [TitleCaseTextFormatter()],
                            textCapitalization: TextCapitalization.words,
                            controller: _customRequirementController,
                            decoration: InputDecoration(
                              hintText: 'Add custom gear/requirement...',
                              isDense: true,
                              filled: true,
                              fillColor: isDark ? AppColors.glassCardDark : Colors.white,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(
                                  color: isDark ? AppColors.glassBorderDark : Colors.black12,
                                ),
                              ),
                            ),
                            onFieldSubmitted: (_) => _addCustomRequirement(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          onPressed: _addCustomRequirement,
                          icon: const Icon(Icons.add_rounded),
                          style: IconButton.styleFrom(backgroundColor: AppColors.sky),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Description / Details
                    Text(
                      'Description & Details *',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isDark ? AppColors.paper : AppColors.lightTextMain,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextFormField(
                      inputFormatters: const [TitleCaseTextFormatter()],
                      textCapitalization: TextCapitalization.words,
                      controller: _descriptionController,
                      maxLines: 4,
                      decoration: InputDecoration(
                        hintText: 'Describe shoot timings, event type, required team size, drone permissions, etc...',
                        filled: true,
                        fillColor: isDark ? AppColors.glassCardDark : Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: isDark ? AppColors.glassBorderDark : Colors.black12,
                          ),
                        ),
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return 'Please provide description details';
                        if (v.trim().length < 10) return 'Description must be at least 10 characters';
                        return null;
                      },
                    ),
                    const SizedBox(height: 24),

                    // Submit Button
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _isSubmitting ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.sky,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          elevation: 0,
                        ),
                        child: _isSubmitting
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(_isEditing ? Icons.save_rounded : Icons.send_rounded, size: 18),
                                  const SizedBox(width: 8),
                                  Text(
                                    _isEditing ? 'Save Changes' : 'Publish Request',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
