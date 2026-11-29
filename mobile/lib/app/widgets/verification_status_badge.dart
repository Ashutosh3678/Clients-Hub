import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/identity_verification.dart';
import '../theme/app_colors.dart';

/// Phase 4H — Verification Status Badge.
///
/// A small tappable pill displayed in the [ChatScreen] app bar showing the
/// current trust state for the conversation participant.
///
/// States:
/// - 🔒 Encrypted (TOFU / unverified) — periwinkle
/// - ✅ Verified — mint green
/// - ⚠ Identity Changed — red
/// - ❓ Unavailable — muted grey
///
/// Tapping opens [IdentityVerificationSheet] via [onTap].
class VerificationStatusBadge extends StatelessWidget {
  const VerificationStatusBadge({
    super.key,
    required this.trustState,
    required this.onTap,
  });

  final IdentityTrustState trustState;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final config = _badgeConfig(trustState);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: config.color.withValues(alpha: isDark ? 0.12 : 0.08),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: config.color.withValues(alpha: isDark ? 0.4 : 0.3),
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(config.icon, size: 10, color: config.color),
            const SizedBox(width: 3),
            Text(
              config.label,
              style: GoogleFonts.outfit(
                fontSize: 10,
                color: config.color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  _BadgeConfig _badgeConfig(IdentityTrustState state) {
    switch (state) {
      case IdentityTrustState.verified:
        return _BadgeConfig(
          icon: Icons.verified_rounded,
          color: AppColors.pastelMint,
          label: 'Verified',
        );
      case IdentityTrustState.identityChanged:
        return _BadgeConfig(
          icon: Icons.warning_amber_rounded,
          color: const Color(0xFFEF4444),
          label: 'Identity Changed',
        );
      case IdentityTrustState.unverified:
        return _BadgeConfig(
          icon: Icons.lock_rounded,
          color: AppColors.sky,
          label: 'E2EE · Not Verified',
        );
      case IdentityTrustState.unavailable:
        return _BadgeConfig(
          icon: Icons.help_outline_rounded,
          color: AppColors.muted,
          label: 'E2EE',
        );
    }
  }
}

class _BadgeConfig {
  const _BadgeConfig({
    required this.icon,
    required this.color,
    required this.label,
  });
  final IconData icon;
  final Color color;
  final String label;
}
