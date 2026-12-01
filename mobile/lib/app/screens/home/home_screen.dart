import '../../providers/language_provider.dart';
import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/client.dart';
import '../../models/studio_event.dart';
import '../../models/user.dart';
import '../clients/client_details_screen.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_provider.dart';
import '../../providers/events_provider.dart';
import '../../providers/notifications_provider.dart';
import '../../providers/theme_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/countdown_chip.dart';
import '../../widgets/event_countdown_banner.dart';
import '../../widgets/monthly_financial_summary_sheet.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/studio_card.dart';
import '../chat/conversation_list_screen.dart';
import '../events/create_event_sheet.dart';
import '../events/event_details_screen.dart';
import '../events/past_events_screen.dart';
import '../events/upcoming_events_screen.dart';
import '../profile/profile_screen.dart';
import '../shell/app_shell.dart';
import '../../routes/smooth_page_route.dart';
import '../requests/photographer_requests_screen.dart';
import '../events/add_past_event_sheet.dart';
import '../search/global_search_screen.dart';
import '../../services/global_search_service.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/launcher_utils.dart';
import '../../widgets/shimmer_loading.dart';


class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  late final PageController _pageController;
  late final PageController _bannerPageController;
  late final AnimationController _staggerController;
  // Pre-cached staggered entrance animations — never recreated on rebuild
  late final Animation<double> _sAnim0;
  late final Animation<double> _sAnim1;
  late final Animation<double> _sAnim2;
  late final Animation<double> _sAnim3;
  late final Animation<double> _sAnim4;
  late final Animation<double> _sAnim5;
  late final Animation<double> _sAnim6;
  late final Animation<double> _sAnim7;
  int _currentCarouselIndex = 0;
  int _currentBannerIndex = 0;
  bool _dismissedHeroAlert = false;
  Timer? _bannerAutoScrollTimer;

  static final _currency = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );

  @override
  void initState() {
    super.initState();
    _pageController = PageController(viewportFraction: 0.88);
    _bannerPageController = PageController(viewportFraction: 1.0);
    _staggerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    )..forward();
    // Cache all staggered intervals once — reused across every rebuild
    _sAnim0 = CurvedAnimation(
      parent: _staggerController,
      curve: const Interval(0.00, 0.25, curve: Curves.easeOutCubic),
    );
    _sAnim1 = CurvedAnimation(
      parent: _staggerController,
      curve: const Interval(0.06, 0.32, curve: Curves.easeOutCubic),
    );
    _sAnim2 = CurvedAnimation(
      parent: _staggerController,
      curve: const Interval(0.12, 0.40, curve: Curves.easeOutCubic),
    );
    _sAnim3 = CurvedAnimation(
      parent: _staggerController,
      curve: const Interval(0.20, 0.50, curve: Curves.easeOutCubic),
    );
    _sAnim4 = CurvedAnimation(
      parent: _staggerController,
      curve: const Interval(0.28, 0.58, curve: Curves.easeOutCubic),
    );
    _sAnim5 = CurvedAnimation(
      parent: _staggerController,
      curve: const Interval(0.35, 0.65, curve: Curves.easeOutCubic),
    );
    _sAnim6 = CurvedAnimation(
      parent: _staggerController,
      curve: const Interval(0.44, 0.72, curve: Curves.easeOutCubic),
    );
    _sAnim7 = CurvedAnimation(
      parent: _staggerController,
      curve: const Interval(0.52, 0.82, curve: Curves.easeOutCubic),
    );

    // Auto-scroll banners every 4 seconds
    _bannerAutoScrollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || !_bannerPageController.hasClients) return;
      final nextPage = (_currentBannerIndex + 1) % 3;
      _bannerPageController.animateToPage(
        nextPage,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOutCubic,
      );
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkProfileCompletionPrompt();
    });
  }

  static bool _profileCompletionPopupShown = false;
  bool _dismissedDiscoveryBanner = false;

  void _checkProfileCompletionPrompt() {
    if (!mounted || _profileCompletionPopupShown) return;
    final user = context.read<AuthProvider>().user;
    if (user == null) return;

    final isMissingStateOrDistrict =
        user.state.trim().isEmpty || user.district.trim().isEmpty;
    final isMissingLocation =
        user.latitude == null || user.longitude == null;
    final isMissingCategories = user.categories.isEmpty;

    if (!isMissingStateOrDistrict && !isMissingLocation && !isMissingCategories) {
      return;
    }

    _profileCompletionPopupShown = true;
    Future.delayed(const Duration(milliseconds: 700), () {
      if (mounted) {
        _showCompleteProfilePopup(
          user: user,
          missingStateDistrict: isMissingStateOrDistrict,
          missingLocation: isMissingLocation,
          missingCategories: isMissingCategories,
        );
      }
    });
  }

  Future<void> _showCompleteProfilePopup({
    required User user,
    required bool missingStateDistrict,
    required bool missingLocation,
    required bool missingCategories,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dlgContext) {
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: dlgContext.cardBg,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: dlgContext.cardBorder,
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [
                        AppColors.sky,
                        AppColors.skyDeep,
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.skyGlow,
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.explore_rounded,
                    color: Colors.white,
                    size: 30,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Complete Your Profile',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.outfit(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: dlgContext.textMain,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Add your location & details so clients and fellow photographers worldwide can discover your studio in the Discover directory.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: dlgContext.textMuted,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: dlgContext.innerBg.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: dlgContext.cardBorder.withValues(alpha: 0.5),
                      width: 1,
                    ),
                  ),
                  child: Column(
                    children: [
                      _buildChecklistRow(
                        dlgContext,
                        icon: Icons.location_city_rounded,
                        title: 'State & District',
                        subtitle: 'For location-based discovery',
                        isSet: !missingStateDistrict,
                      ),
                      Divider(height: 16, color: dlgContext.cardBorder.withValues(alpha: 0.3)),
                      _buildChecklistRow(
                        dlgContext,
                        icon: Icons.my_location_rounded,
                        title: 'Studio Map Pin',
                        subtitle: 'For nearby distance calculations',
                        isSet: !missingLocation,
                      ),
                      Divider(height: 16, color: dlgContext.cardBorder.withValues(alpha: 0.3)),
                      _buildChecklistRow(
                        dlgContext,
                        icon: Icons.camera_alt_outlined,
                        title: 'Photography Roles',
                        subtitle: 'Wedding, Drone, Portrait, etc.',
                        isSet: !missingCategories,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: () => Navigator.of(dlgContext).pop(),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: Text(
                          'Later',
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: dlgContext.textMuted,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: dlgContext.ctaGradient,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.skyGlow,
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ElevatedButton(
                          onPressed: () {
                            Navigator.of(dlgContext).pop();
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ProfileScreen(initialEditing: true),
                              ),
                            );
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            shadowColor: Colors.transparent,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: Text(
                            'Update Profile',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildChecklistRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isSet,
  }) {
    return Row(
      children: [
        Icon(
          icon,
          size: 20,
          color: isSet ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: context.textMain,
                ),
              ),
              Text(
                subtitle,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: context.textMuted,
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: isSet
                ? const Color(0xFF10B981).withValues(alpha: 0.12)
                : const Color(0xFFF59E0B).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isSet ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                size: 13,
                color: isSet ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
              ),
              const SizedBox(width: 4),
              Text(
                isSet ? 'Set' : 'Missing',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isSet ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDiscoveryPromptCard(BuildContext context, User user) {
    if (_dismissedDiscoveryBanner) return const SizedBox.shrink();
    final missingLoc = user.state.trim().isEmpty || user.district.trim().isEmpty;
    final missingCoord = user.latitude == null || user.longitude == null;
    final missingCat = user.categories.isEmpty;
    if (!missingLoc && !missingCoord && !missingCat) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.sky.withValues(alpha: 0.35),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppColors.sky.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.explore_rounded,
              color: AppColors.sky,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Complete Discovery Profile',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.textMain,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Add State, District & Map Location so photographers worldwide can discover you.',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: context.textMuted,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const ProfileScreen(initialEditing: true),
                ),
              );
            },
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              backgroundColor: AppColors.sky.withValues(alpha: 0.12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              'Update',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.sky,
              ),
            ),
          ),
          IconButton(
            icon: Icon(Icons.close_rounded, size: 16, color: context.textMuted),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            onPressed: () => setState(() => _dismissedDiscoveryBanner = true),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    _bannerPageController.dispose();
    _staggerController.dispose();
    _bannerAutoScrollTimer?.cancel();
    super.dispose();
  }

  // Remove _staggered() helper — animations are now cached fields above

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final eventsProvider = context.watch<EventsProvider>();
    final notifsProvider = context.watch<NotificationsProvider?>();
    final chatProvider = context.watch<ChatProvider?>();

    final upcoming = eventsProvider.upcomingEvents;
    final past = eventsProvider.pastEvents.take(4).toList();
    final recentInfoClients = eventsProvider.recentInformationClients;
    final unreadAlerts = notifsProvider?.unreadCount ?? 0;
    final unreadChats = chatProvider?.totalUnreadCount ?? 0;

    final shootsWithin7Days = upcoming.where((e) => e.isWithin7Days).toList();
    final nearestHeroEvent = shootsWithin7Days.isNotEmpty
        ? shootsWithin7Days.first
        : null;

    return Scaffold(
      backgroundColor: context.scaffoldBg,
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              children: [
                // 1. Pastel Liquid Glass Studio Header
                _buildStudioHeader(
                  context,
                  user: user,
                  unreadAlerts: unreadAlerts,
                  unreadChats: unreadChats,
                ),

                // 2. Main Content Body
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      12,
                      16,
                      130 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      // Global search (events, clients, receipts, shortcuts…)
                      _AnimatedSection(
                        animation: _sAnim0,
                        child: _buildSearchEntry(context),
                      ),
                      const SizedBox(height: 12),

                      // Studio Quick Actions
                      _AnimatedSection(
                        animation: _sAnim0,
                        child: _buildQuickActionGrid(context),
                      ),
                      const SizedBox(height: 12),

                      // Compact event-backed financial summary
                      _AnimatedSection(
                        animation: _sAnim1,
                        child: _buildFinancialCards(
                          context,
                          eventsProvider.events,
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Upcoming Shoot is the primary dashboard focus
                      _AnimatedSection(
                        animation: _sAnim2,
                        child: _buildSectionHeader(
                          context,
                          title: 'Upcoming Shoot',
                          badgeCount: upcoming.length,
                          actionLabel: 'See all',
                          onAction: () {
                            Navigator.of(context).push(
                              SmoothPageRoute(
                                builder: (_) => const UpcomingEventsScreen(),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      _AnimatedSection(
                        animation: _sAnim3,
                        child: eventsProvider.isLoading
                            ? _buildUpcomingShimmer()
                            : upcoming.isEmpty
                            ? _buildEmptyUpcomingState(context)
                            : _buildUpcomingCarousel(
                                context,
                                upcoming.take(6).toList(),
                              ),
                      ),
                      const SizedBox(height: 14),

                      // Discovery Profile Completion Banner (if State/District or Coordinates missing)
                      if (user != null) _buildDiscoveryPromptCard(context, user),

                      // Compact promotional banner
                      _AnimatedSection(
                        animation: _sAnim4,
                        child: _buildBannerCarousel(context),
                      ),
                      const SizedBox(height: 16),

                      // 7-Day Countdown Alert Hero Banner
                      if (nearestHeroEvent != null && !_dismissedHeroAlert) ...[
                        _AnimatedSection(
                          animation: _sAnim5,
                          child: EventCountdownBanner(
                            event: nearestHeroEvent,
                            onDismiss: () =>
                                setState(() => _dismissedHeroAlert = true),
                          ),
                        ),
                        const SizedBox(height: 22),
                      ],

                      // Information Inquiries Box (active within 3 days / 72h TTL)
                      if (recentInfoClients.isNotEmpty) ...[
                        _AnimatedSection(
                          animation: _sAnim5,
                          child: _buildInformationInquiriesBox(
                            context,
                            recentInfoClients,
                          ),
                        ),
                        const SizedBox(height: 22),
                      ],

                      const SizedBox(height: 30),

                      // Done Section Header
                      _AnimatedSection(
                        animation: _sAnim6,
                        child: _buildSectionHeader(
                          context,
                          title: 'Past Shoots',
                          actionLabel: 'See all',
                          onAction: () {
                            Navigator.of(context).push(
                              SmoothPageRoute(
                                builder: (_) => const PastEventsScreen(),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 14),

                      _AnimatedSection(
                        animation: _sAnim7,
                        child: past.isEmpty
                            ? StudioCard(
                                borderRadius: 999,
                                padding: const EdgeInsets.all(22),
                                child: Center(
                                  child: Text(
                                    'No shoots yet',
                                    style: TextStyle(
                                      color: context.textMuted.withValues(
                                        alpha: 0.8,
                                      ),
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                              )
                            : Column(
                                children: past
                                    .map(
                                      (event) => Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 12,
                                        ),
                                        child: _buildPastEventCard(
                                          context,
                                          event,
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ================= Loading shimmer for upcoming carousel =================
  Widget _buildUpcomingShimmer() {
    return SizedBox(
      height: 210,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        itemCount: 3,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, _) => const ShimmerCard(rows: 4, height: 210),
      ),
    );
  }

  // ================= 1. Pastel Liquid Glass Studio Header =================
  Widget _buildStudioHeader(
    BuildContext context, {
    required User? user,
    required int unreadAlerts,
    required int unreadChats,
  }) {
    final dateStr = DateFormat('EEE, d MMM').format(DateTime.now());
    final isDark = context.isDark;
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good morning'
        : (hour < 17 ? 'Good afternoon' : 'Good evening');

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(26)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          decoration: BoxDecoration(
            gradient: isDark
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0x59232E44), Color(0x3B151B27)],
                  )
                : const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xF2FFFFFF), Color(0xD9EEF2FF)],
                  ),
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(26),
            ),
            border: Border.all(
              color: isDark ? const Color(0x38A5B4FC) : const Color(0x33818CF8),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.35)
                    : const Color(0x100F172A),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
              BoxShadow(
                color: AppColors.sky.withValues(alpha: isDark ? 0.14 : 0.08),
                blurRadius: 20,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Row(
            children: [
              // Profile Avatar with subtle pastel ring
              GestureDetector(
                onTap: () => Navigator.of(
                  context,
                ).push(SmoothPageRoute(builder: (_) => const ProfileScreen())),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppColors.sky.withValues(alpha: 0.65),
                      width: 1.5,
                    ),
                  ),
                  child: ProfileAvatar(logoUrl: user?.logoUrl, size: 42),
                ),
              ),
              const SizedBox(width: 12),
              // Studio & Greeting
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ShaderMask(
                      blendMode: BlendMode.srcIn,
                      shaderCallback: (bounds) => LinearGradient(
                        colors: isDark
                            ? const [
                                Color(0xFFFFFFFF),
                                Color(0xFFBAE6FD),
                                Color(0xFF818CF8),
                                Color(0xFFC084FC),
                              ]
                            : const [
                                Color(0xFF0F172A),
                                Color(0xFF1E40AF),
                                Color(0xFF6D28D9),
                              ],
                        stops: isDark
                            ? const [0.0, 0.35, 0.75, 1.0]
                            : const [0.0, 0.55, 1.0],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ).createShader(bounds),
                      child: Text(
                        user?.displayStudioName ?? 'Studio',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.playfairDisplay(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          fontStyle: FontStyle.italic,
                          letterSpacing: 0.2,
                          height: 1.15,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          width: 14,
                          height: 2,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(2),
                            gradient: const LinearGradient(
                              colors: [Color(0xFF38BDF8), Color(0xFFA855F7)],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '$greeting · $dateStr',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              color: isDark
                                  ? AppColors.muted
                                  : AppColors.lightTextMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // Theme Toggle
              Container(
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.sky.withValues(alpha: 0.12)
                      : AppColors.sky.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isDark
                        ? AppColors.sky.withValues(alpha: 0.25)
                        : AppColors.sky.withValues(alpha: 0.20),
                    width: 0.9,
                  ),
                ),
                child: IconButton(
                  tooltip: isDark ? 'Light mode' : 'Dark mode',
                  iconSize: 20,
                  color: isDark ? AppColors.sky : AppColors.skyDeep,
                  icon: Icon(
                    isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                  ),
                  onPressed: () =>
                      context.read<ThemeProvider?>()?.toggleTheme(),
                ),
              ),
              const SizedBox(width: 6),
              // Notification Bell
              _buildHeaderNotificationBell(context, unreadAlerts),
              const SizedBox(width: 6),
              // Messages
              _buildHeaderMessagesButton(context, unreadChats),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderNotificationBell(BuildContext context, int unreadAlerts) {
    final isDark = context.isDark;
    return Semantics(
      label: 'Notifications ($unreadAlerts unread)',
      button: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.sky.withValues(alpha: 0.12)
                  : AppColors.sky.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: isDark
                    ? AppColors.sky.withValues(alpha: 0.25)
                    : AppColors.sky.withValues(alpha: 0.20),
                width: 0.9,
              ),
            ),
            child: IconButton(
              tooltip: 'Notifications',
              iconSize: 20,
              color: isDark ? AppColors.sky : AppColors.skyDeep,
              icon: const Icon(Icons.notifications_outlined),
              onPressed: () => NotificationsSheet.show(context),
            ),
          ),
          if (unreadAlerts > 0)
            Positioned(
              right: 2,
              top: 2,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.pastelRose,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                child: Text(
                  unreadAlerts > 9 ? '9+' : '$unreadAlerts',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHeaderMessagesButton(BuildContext context, int unreadChats) {
    final isDark = context.isDark;
    return Semantics(
      label: 'Messages ($unreadChats unread)',
      button: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.sky.withValues(alpha: 0.12)
                  : AppColors.sky.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: isDark
                    ? AppColors.sky.withValues(alpha: 0.25)
                    : AppColors.sky.withValues(alpha: 0.20),
                width: 0.9,
              ),
            ),
            child: IconButton(
              tooltip: 'Messages',
              iconSize: 20,
              color: isDark ? AppColors.sky : AppColors.skyDeep,
              icon: const Icon(Icons.chat_bubble_outline_rounded),
              onPressed: () {
                Navigator.of(context).push(
                  SmoothPageRoute(
                    builder: (_) => const ConversationListScreen(),
                  ),
                );
              },
            ),
          ),
          if (unreadChats > 0)
            Positioned(
              right: 2,
              top: 2,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.sky,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                child: Text(
                  unreadChats > 9 ? '9+' : '$unreadChats',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ================= 1b. Global Search Entry =================
  Widget _buildSearchEntry(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Search the app',
      child: Material(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: const ValueKey('home_global_search'),
          borderRadius: BorderRadius.circular(18),
          onTap: () => GlobalSearchScreen.open(
            context,
            onOpenFeature: _openSearchFeature,
          ),
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: context.cardBorder),
            ),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: context.textMuted, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.tr('Search events, clients, receipts…'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.textMuted, fontSize: 14),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Opens an app shortcut chosen in global search. Runs with Home's
  /// context so tab switching and the Home event pickers keep working.
  void _openSearchFeature(AppFeature feature) {
    if (!mounted) return;
    final ctx = context;
    final shell = AppShellScope.of(ctx);
    void push(Widget screen) =>
        Navigator.of(ctx).push(SmoothPageRoute(builder: (_) => screen));

    switch (feature) {
      case AppFeature.newShoot:
        CreateEventSheet.show(ctx);
      case AppFeature.addPastEvent:
        AddPastEventSheet.show(ctx);
      case AppFeature.upcomingEvents:
        push(const UpcomingEventsScreen());
      case AppFeature.pastEvents:
        push(const PastEventsScreen());
      case AppFeature.calendar:
        shell?.switchTab(1);
      case AppFeature.receipts:
        shell?.switchTab(2);
      case AppFeature.clients:
        shell?.switchTab(3);
      case AppFeature.discover:
        shell?.switchTab(4);
      case AppFeature.requests:
        push(const PhotographerRequestsScreen());
      case AppFeature.messages:
        push(const ConversationListScreen());
      case AppFeature.notifications:
        NotificationsSheet.show(ctx);
      case AppFeature.profile:
        push(const ProfileScreen());
      case AppFeature.addPayment:
        _pickEventAndOpenDetails(ctx, action: _HomeEventAction.payments);
      case AppFeature.addExpense:
        _pickEventAndOpenDetails(ctx, action: _HomeEventAction.expenses);
      case AppFeature.monthlySummary:
        MonthlyFinancialSummarySheet.show(ctx);
    }
  }

  // ================= 2. Studio Quick Action Grid =================
  Widget _buildQuickActionGrid(BuildContext context) {
    final isDark = context.isDark;

    return StudioCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      borderRadius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                context.tr('Quick actions'),
                style: TextStyle(
                  color: isDark ? AppColors.paper : AppColors.lightTextMain,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              // Container(
              //   padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              //   decoration: BoxDecoration(
              //     color: AppColors.sky.withValues(alpha: 0.12),
              //     borderRadius: BorderRadius.circular(6),
              //   ),
              //   // child: const Text(
              //   //   'Quick 4',
              //   //   style: TextStyle(
              //   //     color: AppColors.sky,
              //   //     fontSize: 10,
              //   //     fontWeight: FontWeight.w700,
              //   //   ),
              //   // ),
              // ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _QuickActionItem(
                icon: Icons.camera_alt_rounded,
                label: 'New Shoot',
                color: const Color(0xFF818CF8), // Pastel Periwinkle
                isDark: isDark,
                onTap: () => CreateEventSheet.show(context),
              ),
              _QuickActionItem(
                icon: Icons.receipt_long_rounded,
                label: 'Receipt',
                color: const Color(0xFF93C5FD), // Pastel Soft Sky
                isDark: isDark,
                onTap: () => AppShellScope.of(context)?.switchTab(2),
              ),
              _QuickActionItem(
                icon: Icons.payments_rounded,
                label: 'Payments',
                color: const Color(0xFF6EE7B7), // Pastel Mint
                isDark: isDark,
                onTap: () => _pickEventAndOpenDetails(
                  context,
                  action: _HomeEventAction.payments,
                ),
              ),
              _QuickActionItem(
                icon: Icons.receipt_long_rounded,
                label: 'Expenses',
                color: const Color(0xFFC084FC), // Pastel Lilac
                isDark: isDark,
                onTap: () => _pickEventAndOpenDetails(
                  context,
                  action: _HomeEventAction.expenses,
                ),
              ),
              // Post a requirement or browse photographer requests
              // (moved here from the Discover app bar).
              _QuickActionItem(
                icon: Icons.campaign_rounded,
                label: 'Requests',
                color: const Color(0xFFFDBA74), // Pastel Peach
                isDark: isDark,
                onTap: () => Navigator.of(context).push(
                  SmoothPageRoute(
                    builder: (_) => const PhotographerRequestsScreen(),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ================= 3. Compact Financial Cards =================
  Widget _buildFinancialCards(BuildContext context, List<StudioEvent> events) {
    final received = events.fold<double>(
      0,
      (sum, event) => sum + event.amountReceived,
    );
    final due = events.fold<double>(
      0,
      (sum, event) => sum + event.remainingAmount,
    );
    final expenses = events.fold<double>(
      0,
      (sum, event) => sum + event.totalExpenses,
    );

    final cards = [
      (context.tr('Received'), received, AppColors.pastelMint, Icons.south_west_rounded),
      (context.tr('Due'), due, AppColors.sky, Icons.schedule_rounded),
      (context.tr('Expenses'), expenses, AppColors.pastelRose, Icons.receipt_long_rounded),
    ];

    return Row(
      children: cards
          .map(
            (card) => Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: card == cards.last ? 0 : 8),
                child: StudioCard(
                  padding: const EdgeInsets.fromLTRB(10, 11, 10, 10),
                  borderRadius: 16,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(card.$4, color: card.$3, size: 16),
                      const SizedBox(height: 7),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _currency.format(card.$2),
                          style: TextStyle(
                            color: context.textMain,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Total ${card.$1}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Future<void> _pickEventAndOpenDetails(
    BuildContext context, {
    required _HomeEventAction action,
  }) async {
    final provider = context.read<EventsProvider>();
    final events = provider.events.toList()
      ..sort((a, b) => b.startsAt.compareTo(a.startsAt));

    if (events.isEmpty) {
      AppSnackBar.error(
        context,
        'Create an event before recording payments or expenses.',
      );
      return;
    }

    final selected = await showModalBottomSheet<StudioEvent>(
      context: context,
      backgroundColor: context.cardBg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.62,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        action == _HomeEventAction.payments
                            ? 'Select event for payment'
                            : 'Select event for expense',
                        style: TextStyle(
                          color: context.textMain,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: Icon(Icons.close_rounded, color: context.textMuted),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                  itemCount: events.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    final event = events[index];
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: context.cardBorder),
                      ),
                      tileColor: context.innerBg,
                      leading: CircleAvatar(
                        backgroundColor: context.accentColor.withValues(
                          alpha: 0.14,
                        ),
                        child: Text(
                          event.clientName.isEmpty
                              ? 'E'
                              : event.clientName.characters.first.toUpperCase(),
                          style: TextStyle(
                            color: context.accentColor,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      title: Text(
                        event.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.textMain,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        '${event.clientName} · ${DateFormat('d MMM yyyy').format(event.startsAt)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 12,
                        ),
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: context.textMuted,
                      ),
                      onTap: () => Navigator.pop(sheetContext, event),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!context.mounted || selected == null) return;
    Navigator.of(context).push(
      SmoothPageRoute(
        builder: (_) => EventDetailsScreen(
          eventId: selected.id,
          autoOpenPayment: action == _HomeEventAction.payments,
          autoOpenExpense: action == _HomeEventAction.expenses,
        ),
      ),
    );
  }

  // ================= 3. Promotional Banner Carousel =================
  Widget _buildBannerCarousel(BuildContext context) {
    final banners = [
      _BannerData(
        title: 'Send Bills with QR',
        subtitle: 'Fast & easy receipts to WhatsApp',
        icon: Icons.receipt_long_rounded,
        actionLabel: 'Make Bill',
        color: AppColors.sky,
        onTap: () => AppShellScope.of(context)?.switchTab(2),
      ),
      _BannerData(
        title: 'Plan Studio Shoots',
        subtitle: 'Never double-book wedding dates',
        icon: Icons.calendar_today_rounded,
        actionLabel: 'Calendar',
        color: const Color(0xFFE67E22),
        onTap: () => AppShellScope.of(context)?.switchTab(1),
      ),
      _BannerData(
        title: 'Monthly Earnings',
        subtitle: 'Check income, profit & pending',
        icon: Icons.account_balance_wallet_rounded,
        actionLabel: 'See Profit',
        color: const Color(0xFF059669),
        onTap: () => MonthlyFinancialSummarySheet.show(context),
      ),
    ];

    return Column(
      children: [
        SizedBox(
          height: 112,
          child: PageView.builder(
            controller: _bannerPageController,
            physics: const BouncingScrollPhysics(),
            itemCount: banners.length,
            onPageChanged: (index) {
              setState(() => _currentBannerIndex = index);
            },
            itemBuilder: (context, index) {
              final banner = banners[index];
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: banner.onTap,
                    child: Ink(
                      decoration: BoxDecoration(
                        color: banner.color,
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [
                          BoxShadow(
                            color: banner.color.withValues(alpha: 0.24),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  banner.title,
                                  style: GoogleFonts.outfit(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  banner.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.90),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        banner.actionLabel,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      const Icon(
                                        Icons.arrow_forward_rounded,
                                        color: Colors.white,
                                        size: 11,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.35),
                                width: 1,
                              ),
                            ),
                            child: Icon(
                              banner.icon,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 7),
        // Banner dots
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(banners.length, (index) {
            final isCurrent = index == _currentBannerIndex;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: isCurrent ? 20 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: isCurrent
                    ? context.accentColor
                    : context.cardBorder.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(999),
              ),
            );
          }),
        ),
      ],
    );
  }

  // ================= 4. Section Header =================
  Widget _buildSectionHeader(
    BuildContext context, {
    required String title,
    int? badgeCount,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    final accent = context.accentColor;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  context.tr(title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.outfit(
                    color: context.textMain,
                    fontWeight: FontWeight.w700,
                    fontSize: 19,
                  ),
                ),
              ),
              if (badgeCount != null && badgeCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: accent.withValues(alpha: 0.30)),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: TextStyle(
                      color: accent,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: onAction,
          borderRadius: BorderRadius.circular(999),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.tr(actionLabel),
                  style: TextStyle(
                    color: accent,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 3),
                Icon(Icons.arrow_forward_ios_rounded, color: accent, size: 10),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ================= 5. Upcoming Carousel =================
  Widget _buildUpcomingCarousel(
    BuildContext context,
    List<StudioEvent> events,
  ) {
    final accent = context.accentColor;
    final border = context.cardBorder;

    return Column(
      children: [
        SizedBox(
          height: 266,
          child: PageView.builder(
            controller: _pageController,
            physics: const BouncingScrollPhysics(),
            itemCount: events.length,
            onPageChanged: (index) {
              setState(() => _currentCarouselIndex = index);
            },
            itemBuilder: (context, index) {
              final event = events[index];
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: _buildUpcomingCard(context, event),
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        // Pill-shaped page dots
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(events.length, (index) {
            final isCurrent = index == _currentCarouselIndex;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              margin: const EdgeInsets.symmetric(horizontal: 3.5),
              width: isCurrent ? 24 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: isCurrent ? accent : border.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(999),
              ),
            );
          }),
        ),
      ],
    );
  }

  // ================= 6. Upcoming Shoot Card =================
  Widget _buildUpcomingCard(BuildContext context, StudioEvent event) {
    final dateStr = DateFormat('d MMM yyyy').format(event.startsAt);
    final dayStr = DateFormat('EEEE').format(event.startsAt);
    final remaining = event.remainingAmount;
    final accent = context.accentColor;
    final textMain = context.textMain;
    final textMuted = context.textMuted;
    final isWithin7Days = event.isWithin7Days;

    return StudioCard(
      borderRadius: 28,
      padding: const EdgeInsets.all(18),
      onTap: () {
        Navigator.of(context).push(
          SmoothPageRoute(
            builder: (_) => EventDetailsScreen(eventId: event.id),
          ),
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Top Row: Monogram, Title, Countdown
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      accent.withValues(alpha: 0.28),
                      accent.withValues(alpha: 0.08),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                ),
                child: Center(
                  child: Text(
                    event.clientName.isNotEmpty
                        ? event.clientName.characters.first.toUpperCase()
                        : 'S',
                    style: GoogleFonts.outfit(
                      color: accent,
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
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
                      style: GoogleFonts.outfit(
                        color: textMain,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${event.clientName} · ${event.eventType}',
                      style: TextStyle(
                        color: textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (isWithin7Days)
                CountdownChip(
                  daysLeft: event.daysUntilStart,
                  hoursLeft: event.hoursUntilStart,
                )
              else
                _buildStatusBadge(context, event.status),
            ],
          ),

          // Middle Row: Date, Day & Venue Capsule
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: context.innerBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: context.cardBorder.withValues(alpha: 0.30),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.calendar_month_outlined, color: accent, size: 14),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: event.isMultiDay
                              ? event.dateRangeFormatted('d MMM')
                              : dateStr,
                          style: TextStyle(
                            color: textMain,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextSpan(
                          text: event.isMultiDay
                              ? ' · ${event.location}'
                              : ' · $dayStr · ${event.location}',
                          style: TextStyle(color: textMuted, fontSize: 11.5),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),

          // Progress bar (if workflow is set up)
          if (event.totalTasksCount > 0) ...[
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0, end: event.progressRatio),
                      duration: const Duration(milliseconds: 400),
                      curve: Curves.easeOutCubic,
                      builder: (context, val, _) => LinearProgressIndicator(
                        value: val,
                        minHeight: 5,
                        backgroundColor: context.cardBorder.withValues(
                          alpha: 0.35,
                        ),
                        valueColor: AlwaysStoppedAnimation<Color>(accent),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${event.completedTasksCount} / ${event.totalTasksCount} · ${(event.progressRatio * 100).round()}%',
                  style: TextStyle(
                    color: textMuted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],

          // Bottom Row: Financial status & CTA
          Row(
            children: [
              Expanded(
                child: Text(
                  remaining > 0
                      ? '${_currency.format(remaining)} due'
                      : 'Paid ✓',
                  style: TextStyle(
                    color: remaining > 0
                        ? AppColors.urgencyWarning(context)
                        : const Color(0xFF10B981),
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'View',
                    style: TextStyle(
                      color: accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: accent,
                    size: 10,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ================= 7. Empty State =================
  Widget _buildEmptyUpcomingState(BuildContext context) {
    return StudioCard(
      borderRadius: 32,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: context.accentColor.withValues(alpha: 0.10),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.camera_alt_outlined,
              size: 36,
              color: context.accentColor.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'No shoots yet',
            style: GoogleFonts.outfit(
              color: context.textMain,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Add your first shoot',
            style: TextStyle(color: context.textMuted, fontSize: 13),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () => CreateEventSheet.show(context),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('New Shoot'),
          ),
        ],
      ),
    );
  }

  // ================= 8. Past Event Card =================
  Widget _buildPastEventCard(BuildContext context, StudioEvent event) {
    final dateStr = DateFormat('d MMM yyyy').format(event.startsAt);
    final textMain = context.textMain;
    final textMuted = context.textMuted;
    const statusColor = Color(0xFF10B981);

    return StudioCard(
      borderRadius: 28,
      padding: const EdgeInsets.all(16),
      onTap: () {
        Navigator.of(context).push(
          SmoothPageRoute(
            builder: (_) => EventDetailsScreen(eventId: event.id),
          ),
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      event.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(
                        color: textMain,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$dateStr · ${event.eventType} · ${event.location}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: statusColor.withValues(alpha: 0.30),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Icon(
                      Icons.check_circle_rounded,
                      color: statusColor,
                      size: 12,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Done',
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Financial snapshot ribbon
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: context.innerBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _buildCompactMetric(
                    context,
                    'Total',
                    _currency.format(event.totalAmount),
                  ),
                ),
                Expanded(
                  child: _buildCompactMetric(
                    context,
                    'Got',
                    _currency.format(event.amountReceived),
                  ),
                ),
                Expanded(
                  child: _buildCompactMetric(
                    context,
                    'Spent',
                    _currency.format(event.totalExpenses),
                    valueColor: AppColors.expense(context),
                  ),
                ),
                Expanded(
                  child: _buildCompactMetric(
                    context,
                    'Profit',
                    _currency.format(event.netProfit),
                    valueColor: AppColors.profit(context),
                    isBold: true,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactMetric(
    BuildContext context,
    String label,
    String value, {
    Color? valueColor,
    bool isBold = false,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: context.textMuted,
            fontSize: 10,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyle(
              color: valueColor ?? context.textMain,
              fontSize: 12,
              fontWeight: isBold ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBadge(BuildContext context, EventStatus status) {
    final color = AppColors.statusColor(context, status);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Text(
        status.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _buildInformationInquiriesBox(
    BuildContext context,
    List<Client> clients,
  ) {
    final isDark = context.isDark;
    final textMain = context.textMain;
    final textMuted = context.textMuted;
    final infoColor = isDark
        ? const Color(0xFF38BDF8)
        : const Color(0xFF0284C7);

    return StudioCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: infoColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: infoColor.withValues(alpha: 0.35)),
                ),
                child: Icon(
                  Icons.info_outline_rounded,
                  color: infoColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Information Inquiries',
                      style: GoogleFonts.outfit(
                        color: textMain,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Recent client inquiries (active 15 days)',
                      style: TextStyle(color: textMuted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: infoColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: infoColor.withValues(alpha: 0.4)),
                ),
                child: Text(
                  '${clients.length} New',
                  style: TextStyle(
                    color: infoColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(color: context.cardBorder.withValues(alpha: 0.3), height: 1),
          const SizedBox(height: 10),
          ...clients.map(
            (client) => _buildInformationClientTile(context, client),
          ),
        ],
      ),
    );
  }

  Widget _buildInformationClientTile(BuildContext context, Client client) {
    final textMain = context.textMain;
    final textMuted = context.textMuted;
    final infoColor = context.isDark
        ? const Color(0xFF38BDF8)
        : const Color(0xFF0284C7);
    final timeAgo = _formatInquiryAge(client.createdAt);
    final hasPhone = client.phone.trim().isNotEmpty;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: context.innerBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.cardBorder.withValues(alpha: 0.35)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            Navigator.of(context).push(
              SmoothPageRoute(
                builder: (_) => ClientDetailsScreen(clientId: client.id),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: infoColor.withValues(alpha: 0.18),
                  child: Text(
                    client.name.isNotEmpty
                        ? client.name.characters.first.toUpperCase()
                        : 'C',
                    style: TextStyle(
                      color: infoColor,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              client.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.outfit(
                                color: textMain,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: infoColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              timeAgo,
                              style: TextStyle(
                                color: infoColor,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasPhone ? client.phone : 'Inquiry only',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textMuted, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    elevation: 1,
                  ),
                  onPressed: () {
                    if (hasPhone) {
                      LauncherUtils.makePhoneCall(context, client.phone);
                    } else {
                      Navigator.of(context).push(
                        SmoothPageRoute(
                          builder: (_) =>
                              ClientDetailsScreen(clientId: client.id),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.phone_in_talk_rounded, size: 14),
                  label: const Text(
                    'Call',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatInquiryAge(DateTime? dt) {
    if (dt == null) return 'Recently';
    final now = DateTime.now();
    final diff = now.difference(dt);

    if (diff.inMinutes < 60) {
      if (diff.inMinutes <= 1) return 'Just now';
      return '${diff.inMinutes}m ago';
    } else if (diff.inHours < 24) {
      return 'Today';
    } else if (diff.inHours < 48) {
      return 'Yesterday';
    } else {
      return '${diff.inDays}d ago';
    }
  }
}

// ===================== Quick Action Item Widget =====================
class _QuickActionItem extends StatelessWidget {
  const _QuickActionItem({
    required this.icon,
    required this.label,
    required this.color,
    required this.isDark,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: _PressableButton(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: 0.28),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Icon(icon, color: Colors.white, size: 24),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isDark ? AppColors.paper : const Color(0xFF1F2937),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _HomeEventAction { payments, expenses }

// ===================== Banner Data Model =====================
class _BannerData {
  const _BannerData({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.actionLabel,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final String actionLabel;
  final VoidCallback? onTap;
}

// ===================== Animated Section Widget =====================
class _AnimatedSection extends StatelessWidget {
  const _AnimatedSection({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.03),
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    );
  }
}

// ===================== Pressable Button Widget =====================
class _PressableButton extends StatefulWidget {
  const _PressableButton({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback onTap;

  @override
  State<_PressableButton> createState() => _PressableButtonState();
}

class _PressableButtonState extends State<_PressableButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return GestureDetector(onTap: widget.onTap, child: widget.child);
    }
    return GestureDetector(
      onTapDown: (_) {
        HapticFeedback.lightImpact();
        setState(() => _pressed = true);
      },
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.98 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
