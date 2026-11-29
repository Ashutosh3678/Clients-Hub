import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../models/photographer_request.dart';
import '../../providers/auth_provider.dart';
import '../../routes/smooth_page_route.dart';
import '../../services/photographer_request_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/app_snackbar.dart';
import '../chat/conversation_list_screen.dart';
import 'create_request_sheet.dart';
import 'request_detail_sheet.dart';

class PhotographerRequestsScreen extends StatefulWidget {
  const PhotographerRequestsScreen({
    super.key,
    this.requestService,
  });

  final PhotographerRequestService? requestService;

  @override
  State<PhotographerRequestsScreen> createState() =>
      _PhotographerRequestsScreenState();
}

class _PhotographerRequestsScreenState extends State<PhotographerRequestsScreen>
    with SingleTickerProviderStateMixin {
  late final PhotographerRequestService _requestService;
  late final TabController _tabController;

  bool _isLoadingNearby = false;
  bool _isLoadingMy = false;
  List<PhotographerRequest> _nearbyRequests = [];
  List<PhotographerRequest> _myRequests = [];
  String? _nearbyError;
  String? _myError;

  @override
  void initState() {
    super.initState();
    _requestService = widget.requestService ?? PhotographerRequestService();
    _tabController = TabController(length: 2, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadNearbyRequests(),
      _loadMyRequests(),
    ]);
  }

  Future<void> _loadNearbyRequests() async {
    final auth = context.read<AuthProvider>();
    final token = auth.token;
    if (token == null || token.isEmpty) return;

    final user = auth.user;
    setState(() {
      _isLoadingNearby = true;
      _nearbyError = null;
    });

    try {
      final requests = await _requestService.getNearbyRequests(
        token: token,
        latitude: user?.latitude,
        longitude: user?.longitude,
        city: user?.city,
        district: user?.district,
        state: user?.state,
        maxDistanceKm: 150,
      );

      if (mounted) {
        setState(() {
          _nearbyRequests = requests;
          _isLoadingNearby = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _nearbyError = e.toString().replaceFirst('Exception: ', '');
          _isLoadingNearby = false;
        });
      }
    }
  }

  Future<void> _loadMyRequests() async {
    final auth = context.read<AuthProvider>();
    final token = auth.token;
    if (token == null || token.isEmpty) return;

    setState(() {
      _isLoadingMy = true;
      _myError = null;
    });

    try {
      final requests = await _requestService.getMyRequests(token: token);
      if (mounted) {
        setState(() {
          _myRequests = requests;
          _isLoadingMy = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _myError = e.toString().replaceFirst('Exception: ', '');
          _isLoadingMy = false;
        });
      }
    }
  }

  void _openCreateSheet() async {
    final result = await CreateRequestSheet.show(
      context,
      requestService: _requestService,
    );

    if (result != null && mounted) {
      _loadAll();
      _tabController.animateTo(1); // Switch to "My Requests"
    }
  }

  void _openDetailSheet(PhotographerRequest request) {
    RequestDetailSheet.show(
      context,
      request: request,
      requestService: _requestService,
      onRequestUpdated: (updated) {
        setState(() {
          final nearbyIdx = _nearbyRequests.indexWhere((r) => r.id == updated.id);
          if (nearbyIdx != -1) _nearbyRequests[nearbyIdx] = updated;

          final myIdx = _myRequests.indexWhere((r) => r.id == updated.id);
          if (myIdx != -1) _myRequests[myIdx] = updated;
        });
      },
      onRequestDeleted: () {
        setState(() {
          _myRequests.removeWhere((r) => r.id == request.id);
          _nearbyRequests.removeWhere((r) => r.id == request.id);
        });
      },
    );
  }

  void _openEditSheet(PhotographerRequest request) async {
    final result = await CreateRequestSheet.show(
      context,
      requestService: _requestService,
      existingRequest: request,
    );

    if (result != null && mounted) {
      setState(() {
        final nearbyIdx = _nearbyRequests.indexWhere((r) => r.id == result.id);
        if (nearbyIdx != -1) _nearbyRequests[nearbyIdx] = result;

        final myIdx = _myRequests.indexWhere((r) => r.id == result.id);
        if (myIdx != -1) _myRequests[myIdx] = result;
      });
      AppSnackBar.success(context, 'Requirement updated');
    }
  }

  Future<void> _confirmDeleteRequest(PhotographerRequest req) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Requirement?'),
        content: Text('Are you sure you want to delete "${req.title}"? This cannot be undone.'),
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

    if (confirmed != true || !mounted) return;

    final auth = context.read<AuthProvider>();
    final token = auth.token;
    if (token == null || token.isEmpty) return;

    try {
      await _requestService.deleteRequest(token: token, requestId: req.id);
      if (mounted) {
        setState(() {
          _myRequests.removeWhere((r) => r.id == req.id);
          _nearbyRequests.removeWhere((r) => r.id == req.id);
        });
        AppSnackBar.success(context, 'Requirement deleted successfully');
      }
    } catch (e) {
      if (mounted) {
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
        label = 'RESPONSES';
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildRequestCard(PhotographerRequest req, {required bool isMine}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? AppColors.glassCardDark : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.glassBorderDark : Colors.black12,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openDetailSheet(req),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top row: status & distance/time + actions
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildStatusBadge(req.status),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (req.distanceKm != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.near_me_rounded, size: 12, color: AppColors.sky),
                              const SizedBox(width: 4),
                              Text(
                                '${req.distanceKm!.toStringAsFixed(1)} km away',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.skyDeep,
                                ),
                              ),
                            ],
                          )
                        else if (req.location.city != null && req.location.city!.isNotEmpty)
                          Text(
                            req.location.city!,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              color: isDark ? AppColors.muted : Colors.black54,
                            ),
                          ),
                        if (isMine) ...[
                          const SizedBox(width: 4),
                          PopupMenuButton<String>(
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              Icons.more_vert_rounded,
                              size: 18,
                              color: isDark ? AppColors.muted : Colors.black45,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            onSelected: (val) {
                              if (val == 'edit') {
                                _openEditSheet(req);
                              } else if (val == 'delete') {
                                _confirmDeleteRequest(req);
                              }
                            },
                            itemBuilder: (ctx) => [
                              PopupMenuItem(
                                value: 'edit',
                                child: Row(
                                  children: [
                                    const Icon(Icons.edit_rounded, size: 18, color: AppColors.sky),
                                    const SizedBox(width: 8),
                                    Text('Edit', style: GoogleFonts.plusJakartaSans(fontSize: 13)),
                                  ],
                                ),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Row(
                                  children: [
                                    const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                                    const SizedBox(width: 8),
                                    Text('Delete', style: GoogleFonts.plusJakartaSans(fontSize: 13, color: Colors.redAccent)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // Title
                Text(
                  req.title,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: isDark ? AppColors.paper : AppColors.lightTextMain,
                  ),
                ),
                const SizedBox(height: 4),

                // Location line
                Row(
                  children: [
                    const Icon(Icons.location_on_rounded, size: 14, color: AppColors.sky),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        req.location.displayName.isNotEmpty
                            ? req.location.displayName
                            : req.location.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: isDark ? AppColors.muted : Colors.black54,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),

                // Date & Budget row
                Row(
                  children: [
                    const Icon(Icons.calendar_today_rounded, size: 13, color: AppColors.sky),
                    const SizedBox(width: 4),
                    Text(
                      req.eventDate,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isDark ? AppColors.paper : AppColors.lightTextMain,
                      ),
                    ),
                    if (req.budget.isNotEmpty) ...[
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.sky.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          req.budget,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.skyDeep,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    Text(
                      isMine
                          ? '${req.responsesCount} responses'
                          : (req.hasUserResponded ? 'Responded ✓' : '${req.responsesCount} responses'),
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: req.hasUserResponded
                            ? const Color(0xFF059669)
                            : (isDark ? AppColors.muted : Colors.black45),
                      ),
                    ),
                  ],
                ),

                // Requirements chips preview
                if (req.requirements.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: req.requirements.take(3).map((r) {
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: isDark ? AppColors.glassInnerDark : AppColors.skyLight,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          r,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: isDark ? AppColors.paper : AppColors.skyDeep,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppColors.ink : AppColors.lightScaffold,
      appBar: AppBar(
        title: Text(
          'Photographer Requests',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        elevation: 0,
        backgroundColor: isDark ? AppColors.glassSurfaceDark : Colors.white,
        actions: [
          IconButton(
            tooltip: 'Messages',
            icon: const Icon(Icons.chat_bubble_outline_rounded),
            onPressed: () {
              Navigator.of(context).push(
                SmoothPageRoute(
                  builder: (_) => const ConversationListScreen(),
                ),
              );
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.sky,
          unselectedLabelColor: isDark ? AppColors.muted : Colors.black54,
          indicatorColor: AppColors.sky,
          labelStyle: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
          tabs: const [
            Tab(text: 'Available Requests'),
            Tab(text: 'My Requests'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openCreateSheet,
        backgroundColor: AppColors.sky,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: Text(
          'Post Requirement',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          // Available Requests Tab
          RefreshIndicator(
            onRefresh: _loadNearbyRequests,
            child: _isLoadingNearby
                ? const Center(child: CircularProgressIndicator())
                : _nearbyError != null
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(_nearbyError!),
                            const SizedBox(height: 12),
                            ElevatedButton(
                              onPressed: _loadNearbyRequests,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    : _nearbyRequests.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.all(32),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.campaign_outlined,
                                    size: 54,
                                    color: isDark ? Colors.white24 : Colors.black26,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'No Open Requests Nearby',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Requests posted by studios in your area or matching your gear will show up here.',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 13,
                                      color: isDark ? AppColors.muted : Colors.black54,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.only(top: 8, bottom: 80),
                            itemCount: _nearbyRequests.length,
                            itemBuilder: (ctx, i) => _buildRequestCard(
                              _nearbyRequests[i],
                              isMine: false,
                            ),
                          ),
          ),

          // My Requests Tab
          RefreshIndicator(
            onRefresh: _loadMyRequests,
            child: _isLoadingMy
                ? const Center(child: CircularProgressIndicator())
                : _myError != null
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(_myError!),
                            const SizedBox(height: 12),
                            ElevatedButton(
                              onPressed: _loadMyRequests,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    : _myRequests.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.all(32),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.post_add_rounded,
                                    size: 54,
                                    color: isDark ? Colors.white24 : Colors.black26,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'No Requirements Posted',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: isDark ? AppColors.paper : AppColors.lightTextMain,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Need extra drones, LED walls, or photographers for an upcoming shoot? Post a requirement to reach nearby pros.',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 13,
                                      color: isDark ? AppColors.muted : Colors.black54,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  ElevatedButton.icon(
                                    onPressed: _openCreateSheet,
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('Post First Requirement'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.sky,
                                      foregroundColor: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.only(top: 8, bottom: 80),
                            itemCount: _myRequests.length,
                            itemBuilder: (ctx, i) => _buildRequestCard(
                              _myRequests[i],
                              isMine: true,
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}
