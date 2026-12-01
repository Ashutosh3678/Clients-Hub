import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/photographer_profile.dart';
import '../services/api_config.dart';
import '../theme/app_colors.dart';
import 'shimmer_loading.dart';
import 'star_rating.dart';

enum NearYouStatus { loading, ready, needsLocation, error }

/// "Near you" strip at the top of Discover: photographers closest to the
/// signed-in user's studio, nearest first, with one-tap call and chat.
class NearYouSection extends StatelessWidget {
  const NearYouSection({
    super.key,
    required this.status,
    required this.photographers,
    required this.radiusKm,
    required this.onOpen,
    required this.onCall,
    required this.onChat,
    required this.onAddLocation,
    required this.onRetry,
  });

  final NearYouStatus status;
  final List<PhotographerProfile> photographers;
  final int radiusKm;
  final ValueChanged<PhotographerProfile> onOpen;
  final ValueChanged<PhotographerProfile> onCall;
  final ValueChanged<PhotographerProfile> onChat;
  final VoidCallback onAddLocation;
  final VoidCallback onRetry;

  static const double cardWidth = 172;
  static const double stripHeight = 186;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('near_you_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.near_me_rounded, size: 18, color: AppColors.sky),
            const SizedBox(width: 6),
            Text(
              'Near you',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: context.textMain,
              ),
            ),
            const SizedBox(width: 8),
            if (status == NearYouStatus.ready && photographers.isNotEmpty)
              Expanded(
                child: Text(
                  'within $radiusKm km of your studio',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(fontSize: 12, color: context.textMuted),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _body(context),
        const SizedBox(height: 18),
        Text(
          'All photographers',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: context.textMuted,
          ),
        ),
      ],
    );
  }

  Widget _body(BuildContext context) {
    switch (status) {
      case NearYouStatus.loading:
        return SizedBox(
          height: stripHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: 3,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, _) => const ShimmerBox(width: cardWidth, height: stripHeight, borderRadius: 18),
          ),
        );
      case NearYouStatus.needsLocation:
        return _notice(
          context,
          icon: Icons.add_location_alt_rounded,
          text: 'Add your studio location to see photographers near you.',
          action: 'Add location',
          onPressed: onAddLocation,
        );
      case NearYouStatus.error:
        return _notice(
          context,
          icon: Icons.cloud_off_rounded,
          text: 'Could not load nearby photographers.',
          action: 'Retry',
          onPressed: onRetry,
        );
      case NearYouStatus.ready:
        if (photographers.isEmpty) {
          return _notice(
            context,
            icon: Icons.travel_explore_rounded,
            text: 'No photographers within $radiusKm km of your studio yet.',
          );
        }
        return SizedBox(
          height: stripHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: photographers.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) => _NearYouCard(
              photographer: photographers[i],
              onOpen: onOpen,
              onCall: onCall,
              onChat: onChat,
            ),
          ),
        );
    }
  }

  Widget _notice(
    BuildContext context, {
    required IconData icon,
    required String text,
    String? action,
    VoidCallback? onPressed,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.cardBorder),
      ),
      child: Row(
        children: [
          Icon(icon, color: AppColors.sky, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: GoogleFonts.plusJakartaSans(fontSize: 13, color: context.textMain)),
          ),
          if (action != null) ...[
            const SizedBox(width: 8),
            TextButton(onPressed: onPressed, child: Text(action)),
          ],
        ],
      ),
    );
  }
}

class _NearYouCard extends StatelessWidget {
  const _NearYouCard({
    required this.photographer,
    required this.onOpen,
    required this.onCall,
    required this.onChat,
  });

  final PhotographerProfile photographer;
  final ValueChanged<PhotographerProfile> onOpen;
  final ValueChanged<PhotographerProfile> onCall;
  final ValueChanged<PhotographerProfile> onChat;

  String get _distance {
    final km = photographer.distanceKm;
    if (km == null) return photographer.displayLocation;
    if (km < 1) return '${(km * 1000).round()} m away';
    return '${km.toStringAsFixed(km < 10 ? 1 : 0)} km away';
  }

  @override
  Widget build(BuildContext context) {
    final logo = ApiConfig.resolveMedia(photographer.logoUrl);
    final name = photographer.displayName;
    final initial = name.isEmpty ? '?' : name.substring(0, 1).toUpperCase();

    return Material(
      color: context.cardBg,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => onOpen(photographer),
        child: Container(
          width: NearYouSection.cardWidth,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: context.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: AppColors.sky.withValues(alpha: 0.2),
                    foregroundImage: logo.startsWith('http') ? NetworkImage(logo) : null,
                    child: Text(
                      initial,
                      style: const TextStyle(color: AppColors.sky, fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // Shrinks (never overflows) with large text sizes.
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: RatingBadge(
                          average: photographer.ratingAverage,
                          count: photographer.ratingCount,
                          fontSize: 10.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: context.textMain,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  const Icon(Icons.place_rounded, size: 13, color: AppColors.sky),
                  const SizedBox(width: 3),
                  Expanded(
                    child: Text(
                      _distance,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(fontSize: 12, color: context.textMuted),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Row(
                children: [
                  if (photographer.phone.isNotEmpty) ...[
                    Expanded(
                      child: _ActionButton(
                        icon: Icons.call_rounded,
                        label: 'Call',
                        semanticLabel: 'Call $name',
                        onTap: () => onCall(photographer),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: _ActionButton(
                      icon: Icons.chat_bubble_rounded,
                      label: 'Chat',
                      semanticLabel: 'Chat with $name',
                      onTap: () => onChat(photographer),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: Material(
        color: AppColors.sky.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: AppColors.sky),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: const TextStyle(color: AppColors.sky, fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
