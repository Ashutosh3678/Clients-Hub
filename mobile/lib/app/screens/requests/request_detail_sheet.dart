import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../models/local_conversation.dart';
import '../../models/photographer_request.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_provider.dart';
import '../../routes/smooth_page_route.dart';
import '../../services/photographer_request_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/app_snackbar.dart';
import '../../widgets/venue_directions.dart';
import '../chat/chat_screen.dart';
import 'create_request_sheet.dart';
import '../../utils/title_case_formatter.dart';

class RequestDetailSheet extends StatefulWidget {
  const RequestDetailSheet({
    super.key,
    required this.request,
    this.requestService,
    this.onRequestUpdated,
    this.onRequestDeleted,
  });

  final PhotographerRequest request;
  final PhotographerRequestService? requestService;
  final ValueChanged<PhotographerRequest>? onRequestUpdated;
  final VoidCallback? onRequestDeleted;

  static Future<void> show(
    BuildContext context, {
    required PhotographerRequest request,
    PhotographerRequestService? requestService,
    ValueChanged<PhotographerRequest>? onRequestUpdated,
    VoidCallback? onRequestDeleted,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.65),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => RequestDetailSheet(
        request: request,
        requestService: requestService,
        onRequestUpdated: onRequestUpdated,
        onRequestDeleted: onRequestDeleted,
      ),
    );
  }

  @override
  State<RequestDetailSheet> createState() => _RequestDetailSheetState();
}

class _RequestDetailSheetState extends State<RequestDetailSheet> {
  late final PhotographerRequestService _requestService;
  late PhotographerRequest _request;
  bool _isLoading = false;
  bool _isSubmittingResponse = false;

  // Response form controllers
  final _responseFormKey = GlobalKey<FormState>();
  final _availabilityController = TextEditingController();
  final _equipmentController = TextEditingController();
  final _servicesController = TextEditingController();
  final _priceQuoteController = TextEditingController();
  final _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _request = widget.request;
    _requestService = widget.requestService ?? PhotographerRequestService();
    _refreshRequestDetails();
  }

  @override
  void dispose() {
    _availabilityController.dispose();
    _equipmentController.dispose();
    _servicesController.dispose();
    _priceQuoteController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _refreshRequestDetails() async {
    final auth = context.read<AuthProvider>();
    final token = auth.token;
    if (token == null || token.isEmpty) return;

    setState(() => _isLoading = true);
    try {
      final updated = await _requestService.getRequestById(
        token: token,
        id: _request.id,
      );
      if (mounted) {
        setState(() {
          _request = updated;
          _isLoading = false;
        });
        widget.onRequestUpdated?.call(updated);
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _submitResponse() async {
    if (!_responseFormKey.currentState!.validate()) return;

    final auth = context.read<AuthProvider>();
    final token = auth.token;
    if (token == null || token.isEmpty) {
      AppSnackBar.error(context, 'You must be signed in');
      return;
    }

    setState(() => _isSubmittingResponse = true);
    try {
      final updated = await _requestService.submitResponse(
        token: token,
        requestId: _request.id,
        availability: _availabilityController.text.trim(),
        equipment: _equipmentController.text.trim(),
        services: _servicesController.text.trim(),
        priceQuote: _priceQuoteController.text.trim(),
        notes: _notesController.text.trim(),
      );

      if (mounted) {
        setState(() {
          _request = updated;
          _isSubmittingResponse = false;
        });
        widget.onRequestUpdated?.call(updated);
        AppSnackBar.success(context, 'Response sent to requester successfully!');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmittingResponse = false);
        AppSnackBar.error(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  Future<void> _acceptResponse(String responseId) async {
    final auth = context.read<AuthProvider>();
    final token = auth.token;
    if (token == null || token.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Accept Photographer?'),
        content: const Text(
          'Accepting this response will close the request for other photographers. You can then connect directly.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.sky,
              foregroundColor: Colors.white,
            ),
            child: const Text('Accept'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => _isLoading = true);
    try {
      final updated = await _requestService.acceptResponse(
        token: token,
        requestId: _request.id,
        responseId: responseId,
      );

      if (mounted) {
        setState(() {
          _request = updated;
          _isLoading = false;
        });
        widget.onRequestUpdated?.call(updated);
        AppSnackBar.success(context, 'Photographer accepted! Request marked as filled.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        AppSnackBar.error(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  Future<void> _updateStatus(String status) async {
    final auth = context.read<AuthProvider>();
    final token = auth.token;
    if (token == null || token.isEmpty) return;

    setState(() => _isLoading = true);
    try {
      final updated = await _requestService.updateStatus(
        token: token,
        requestId: _request.id,
        status: status,
      );

      if (mounted) {
        setState(() {
          _request = updated;
          _isLoading = false;
        });
        widget.onRequestUpdated?.call(updated);
        AppSnackBar.info(
          context,
          'Request status updated to $status',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        AppSnackBar.error(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  Future<void> _openEdit() async {
    final updated = await CreateRequestSheet.show(
      context,
      requestService: _requestService,
      existingRequest: _request,
    );

    if (updated != null && mounted) {
      setState(() {
        _request = updated;
      });
      widget.onRequestUpdated?.call(updated);
    }
  }

  Future<void> _confirmDelete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Requirement?'),
        content: Text('Are you sure you want to delete "${_request.title}"? This action cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    final auth = context.read<AuthProvider>();
    final token = auth.token;
    if (token == null || token.isEmpty) return;

    setState(() => _isLoading = true);
    try {
      await _requestService.deleteRequest(token: token, requestId: _request.id);
      if (mounted) {
        widget.onRequestDeleted?.call();
        Navigator.of(context).pop();
        AppSnackBar.success(context, 'Requirement deleted successfully');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        AppSnackBar.error(context, e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Widget _buildStatusBadge(String status) {
    Color bg;
    Color fg;
    String label;

    switch (status) {
      case 'accepted':
        bg = AppColors.pastelMint.withValues(alpha: 0.2);
        fg = const Color(0xFF059669);
        label = 'ACCEPTED';
        break;
      case 'responses':
        bg = AppColors.sky.withValues(alpha: 0.2);
        fg = AppColors.skyDeep;
        label = 'HAS RESPONSES';
        break;
      case 'closed':
      case 'cancelled':
        bg = Colors.grey.withValues(alpha: 0.2);
        fg = Colors.grey.shade700;
        label = status.toUpperCase();
        break;
      case 'open':
      default:
        bg = Colors.green.withValues(alpha: 0.15);
        fg = Colors.green.shade700;
        label = 'OPEN';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currentUserId = context.read<AuthProvider>().user?.id;
    final isRequester = currentUserId != null && currentUserId == _request.requesterId;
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
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _buildStatusBadge(_request.status),
                          const SizedBox(width: 8),
                          if (_request.distanceKm != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: isDark ? AppColors.glassCardDark : Colors.grey.shade100,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.near_me_rounded, size: 12, color: AppColors.sky),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${_request.distanceKm!.toStringAsFixed(1)} km away',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _request.title,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: isDark ? AppColors.paper : AppColors.lightTextMain,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isRequester) ...[
                  IconButton(
                    tooltip: 'Edit Requirement',
                    icon: const Icon(Icons.edit_rounded, size: 20),
                    onPressed: _openEdit,
                  ),
                  IconButton(
                    tooltip: 'Delete Requirement',
                    icon: const Icon(Icons.delete_outline_rounded, size: 20, color: Colors.redAccent),
                    onPressed: _confirmDelete,
                  ),
                ],
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Content
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Meta Info Row
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: isDark ? AppColors.glassCardDark : Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isDark ? AppColors.glassBorderDark : Colors.black12,
                            ),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.person_rounded, size: 16, color: AppColors.sky),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Posted by: ${_request.requesterStudioName.isNotEmpty ? _request.requesterStudioName : _request.requesterUsername}',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  const Icon(Icons.location_on_rounded, size: 16, color: AppColors.sky),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _request.location.displayName.isNotEmpty
                                          ? _request.location.displayName
                                          : _request.location.name,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 13,
                                        color: isDark ? AppColors.muted : Colors.black87,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Padding(
                                padding: const EdgeInsets.only(left: 24, top: 6),
                                child: VenueDirections(
                                  latitude: _request.location.latitude,
                                  longitude: _request.location.longitude,
                                  placeId: _request.location.placeId,
                                  address: _request.location.displayName.isNotEmpty
                                      ? _request.location.displayName
                                      : _request.location.name,
                                  originLatitude: context.read<AuthProvider>().user?.latitude,
                                  originLongitude: context.read<AuthProvider>().user?.longitude,
                                  originLabel: 'your studio',
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  const Icon(Icons.calendar_month_rounded, size: 16, color: AppColors.sky),
                                  const SizedBox(width: 8),
                                  Text(
                                    _request.eventDate,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 13,
                                      color: isDark ? AppColors.muted : Colors.black87,
                                    ),
                                  ),
                                  if (_request.eventTime.isNotEmpty) ...[
                                    const SizedBox(width: 14),
                                    const Icon(Icons.access_time_rounded, size: 16, color: AppColors.sky),
                                    const SizedBox(width: 6),
                                    Text(
                                      _request.eventTime,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 13,
                                        color: isDark ? AppColors.muted : Colors.black87,
                                      ),
                                    ),
                                  ],
                                  if (_request.budget.isNotEmpty) ...[
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AppColors.sky.withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        _request.budget,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.skyDeep,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Requirements Tags
                        if (_request.requirements.isNotEmpty) ...[
                          Text(
                            'Required Gear & Services',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: isDark ? AppColors.paper : AppColors.lightTextMain,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _request.requirements.map((req) {
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: AppColors.sky.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: AppColors.sky.withValues(alpha: 0.3),
                                  ),
                                ),
                                child: Text(
                                  req,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isDark ? AppColors.paper : AppColors.skyDeep,
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 16),
                        ],

                        // Description
                        Text(
                          'Description',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: isDark ? AppColors.paper : AppColors.lightTextMain,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: isDark ? AppColors.glassCardDark : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isDark ? AppColors.glassBorderDark : Colors.black12,
                            ),
                          ),
                          child: Text(
                            _request.description,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13,
                              height: 1.4,
                              color: isDark ? AppColors.paper : AppColors.lightTextMain,
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Section 1: Requester Controls & Received Responses
                        if (isRequester) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Responses (${_request.responses?.length ?? _request.responsesCount})',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                ),
                              ),
                              if (!_request.isClosed)
                                TextButton.icon(
                                  onPressed: () => _updateStatus('closed'),
                                  icon: const Icon(Icons.cancel_outlined, size: 16),
                                  label: const Text('Close Request'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.redAccent,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),

                          if (_request.responses == null || _request.responses!.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(24),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isDark ? AppColors.glassCardDark : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                'No responses received yet. Nearby photographers will see your request.',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  color: isDark ? AppColors.muted : Colors.black54,
                                ),
                              ),
                            )
                          else
                            ..._request.responses!.map((resp) {
                              final isAccepted = resp.status == 'accepted';
                              return Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: isAccepted
                                      ? AppColors.pastelMint.withValues(alpha: 0.1)
                                      : (isDark ? AppColors.glassCardDark : Colors.white),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: isAccepted
                                        ? AppColors.pastelMint
                                        : (isDark ? AppColors.glassBorderDark : Colors.black12),
                                    width: isAccepted ? 2 : 1,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            resp.photographerStudioName.isNotEmpty
                                                ? resp.photographerStudioName
                                                : resp.photographerUsername,
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                              color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                            ),
                                          ),
                                        ),
                                        if (isAccepted)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: AppColors.pastelMint,
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: const Text(
                                              'ACCEPTED',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                                color: Colors.black87,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    if (resp.photographerCity.isNotEmpty)
                                      Text(
                                        resp.photographerCity,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          color: isDark ? AppColors.muted : Colors.black54,
                                        ),
                                      ),
                                    const SizedBox(height: 8),

                                    if (resp.priceQuote.isNotEmpty)
                                      Text(
                                        'Quote: ${resp.priceQuote}',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.skyDeep,
                                        ),
                                      ),
                                    if (resp.equipment.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          'Gear: ${resp.equipment}',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                          ),
                                        ),
                                      ),
                                    if (resp.availability.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          'Availability: ${resp.availability}',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            color: isDark ? AppColors.muted : Colors.black54,
                                          ),
                                        ),
                                      ),
                                    if (resp.notes.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          'Note: ${resp.notes}',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            fontStyle: FontStyle.italic,
                                            color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                          ),
                                        ),
                                      ),
                                    const SizedBox(height: 12),

                                    // Action buttons for response
                                    Row(
                                      children: [
                                        Expanded(
                                          child: OutlinedButton.icon(
                                            onPressed: () => _openChat(
                                              context,
                                              recipientId: resp.photographerId,
                                              recipientUsername: resp.photographerStudioName.isNotEmpty
                                                  ? resp.photographerStudioName
                                                  : resp.photographerUsername,
                                            ),
                                            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                                            label: const Text('Chat'),
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: AppColors.sky,
                                              side: const BorderSide(color: AppColors.sky),
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(10),
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (_request.isOpen && !isAccepted) ...[
                                          const SizedBox(width: 10),
                                          Expanded(
                                            flex: 2,
                                            child: ElevatedButton.icon(
                                              onPressed: () => _acceptResponse(resp.id),
                                              icon: const Icon(Icons.check_circle_outline_rounded, size: 16),
                                              label: const Text('Accept Offer'),
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: AppColors.sky,
                                                foregroundColor: Colors.white,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius: BorderRadius.circular(10),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            }),
                        ]

                        // Section 2: Non-requester Photographer View
                        else ...[
                          if (_request.hasUserResponded || _request.myResponse != null) ...[
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: AppColors.pastelMint.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.pastelMint.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.check_circle_rounded, color: Colors.green),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Response Submitted',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                          ),
                                        ),
                                        Text(
                                          _request.isAccepted && _request.acceptedPhotographerId == currentUserId
                                              ? 'Congratulations! The requester accepted your offer.'
                                              : 'The requester will review your gear offer and availability.',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            color: isDark ? AppColors.muted : Colors.black54,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () => _openChat(
                                  context,
                                  recipientId: _request.requesterId,
                                  recipientUsername: _request.requesterStudioName.isNotEmpty
                                      ? _request.requesterStudioName
                                      : _request.requesterUsername,
                                ),
                                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                                label: const Text('Chat with Requester'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.sky,
                                  side: const BorderSide(color: AppColors.sky),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                              ),
                            ),
                          ]
                          else if (_request.isOpen) ...[
                            Text(
                              'Respond to this Request',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: isDark ? AppColors.paper : AppColors.lightTextMain,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Form(
                              key: _responseFormKey,
                              child: Column(
                                children: [
                                  TextFormField(
                                    inputFormatters: const [TitleCaseTextFormatter()],
                                    textCapitalization: TextCapitalization.words,
                                    controller: _availabilityController,
                                    decoration: InputDecoration(
                                      labelText: 'Your Availability *',
                                      hintText: 'e.g. Available full day on event date',
                                      filled: true,
                                      fillColor: isDark ? AppColors.glassCardDark : Colors.white,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                    validator: (v) => v == null || v.trim().isEmpty
                                        ? 'Please state your availability'
                                        : null,
                                  ),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    inputFormatters: const [TitleCaseTextFormatter()],
                                    textCapitalization: TextCapitalization.words,
                                    controller: _equipmentController,
                                    decoration: InputDecoration(
                                      labelText: 'Equipment / Crew Offered',
                                      hintText: 'e.g. DJI Mavic 3 Pro, 2x FX3, P3 LED Wall',
                                      filled: true,
                                      fillColor: isDark ? AppColors.glassCardDark : Colors.white,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    inputFormatters: const [TitleCaseTextFormatter()],
                                    textCapitalization: TextCapitalization.words,
                                    controller: _priceQuoteController,
                                    decoration: InputDecoration(
                                      labelText: 'Price Quote (Optional)',
                                      hintText: 'e.g. ₹15,000 all inclusive',
                                      prefixIcon: const Icon(Icons.currency_rupee_rounded, size: 18),
                                      filled: true,
                                      fillColor: isDark ? AppColors.glassCardDark : Colors.white,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    inputFormatters: const [TitleCaseTextFormatter()],
                                    textCapitalization: TextCapitalization.words,
                                    controller: _notesController,
                                    maxLines: 2,
                                    decoration: InputDecoration(
                                      labelText: 'Notes / Portfolio Link (Optional)',
                                      hintText: 'Any extra details or portfolio links...',
                                      filled: true,
                                      fillColor: isDark ? AppColors.glassCardDark : Colors.white,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  SizedBox(
                                    width: double.infinity,
                                    height: 48,
                                    child: ElevatedButton(
                                      onPressed: _isSubmittingResponse ? null : _submitResponse,
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppColors.sky,
                                        foregroundColor: Colors.white,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                      ),
                                      child: _isSubmittingResponse
                                          ? const SizedBox(
                                              width: 20,
                                              height: 20,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: Colors.white,
                                              ),
                                            )
                                          : Text(
                                              'Send Offer to Requester',
                                              style: GoogleFonts.plusJakartaSans(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else
                            Container(
                              padding: const EdgeInsets.all(16),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isDark ? AppColors.glassCardDark : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                'This request is no longer accepting new responses.',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  color: isDark ? AppColors.muted : Colors.black54,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _openChat(
    BuildContext context, {
    required String recipientId,
    String? recipientUsername,
  }) async {
    final chat = context.read<ChatProvider?>();
    if (chat == null) {
      AppSnackBar.error(context, 'Chat service is unavailable');
      return;
    }
    final myId = chat.currentUserId;
    if (myId == null || myId.isEmpty) {
      AppSnackBar.error(context, 'You must be signed in to chat');
      return;
    }
    if (myId == recipientId) {
      AppSnackBar.info(context, 'Cannot start a chat with yourself');
      return;
    }

    if (recipientUsername != null && recipientUsername.isNotEmpty) {
      chat.setUserDisplayName(recipientId, recipientUsername);
    }

    // The server conversation (real id + participants) is required for
    // messages to be accepted; a locally invented "conv_<a>_<b>" id is
    // rejected by the relay, so nothing would ever be delivered.
    final LocalConversation conv;
    try {
      conv = await chat.getOrCreateDirectConversation(
        recipientUserId: recipientId,
        fallbackDisplayName: recipientUsername,
      );
    } on SecureChatUnavailableException catch (e) {
      if (context.mounted) AppSnackBar.error(context, e.message);
      return;
    } catch (_) {
      if (context.mounted) {
        AppSnackBar.error(context, "Couldn't start this chat. Please try again.");
      }
      return;
    }
    if (!context.mounted) return;

    Navigator.of(context).push(
      SmoothPageRoute(
        builder: (_) => ChatScreen(conversation: conv),
      ),
    );
  }
}
