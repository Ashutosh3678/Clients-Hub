import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr/qr.dart';

import '../../models/identity_verification.dart';
import '../../services/identity_fingerprint_service.dart';
import '../../services/identity_verification_service.dart';
import '../../theme/app_colors.dart';

/// Phase 4H — Cryptographic Identity Verification Bottom Sheet.
///
/// Renders:
///  1. Trust state header with contextual icon and label.
///  2. Own QR code for the local user to share (rendered via [_QrPainter]).
///  3. Combined Safety Number (formatted numeric, 12 × 5 digits).
///  4. Fingerprint comparison section (hex-formatted, local + remote).
///  5. Identity-changed warning banner.
///  6. "Mark as Verified" / "Remove Verification" action button.
///  7. Copy buttons for fingerprint / safety number.
///
/// Security invariants:
///  - Never labels trust as "Verified" unless [IdentityTrustState.verified].
///  - Never passes private key material, auth tokens or plaintext to this widget.
///  - Identity-changed state never auto-resolves; requires explicit user acknowledgment.
class IdentityVerificationSheet extends StatefulWidget {
  const IdentityVerificationSheet._({
    required this.currentUserId,
    required this.currentDeviceId,
    required this.targetUserId,
    required this.targetDeviceId,
    required this.verificationInfo,
    required this.ownQrPayload,
    required this.verificationService,
  });

  final String currentUserId;
  final String currentDeviceId;
  final String targetUserId;
  final String targetDeviceId;
  final IdentityVerificationInfo verificationInfo;
  final VerificationQrPayload? ownQrPayload;
  final IdentityVerificationService verificationService;

  /// Shows the identity verification bottom sheet.
  ///
  /// Loads the user's own QR payload and current verification state before
  /// opening the sheet. Errors are displayed inside the sheet, never thrown
  /// to callers (the sheet must remain safe to open in all states).
  static Future<void> show(
    BuildContext context, {
    required String currentUserId,
    required String currentDeviceId,
    required String targetUserId,
    required String targetDeviceId,
    IdentityVerificationInfo? verificationInfo,
    IdentityVerificationService? verificationService,
  }) async {
    final service = verificationService ?? IdentityVerificationService.instance;

    // Load own QR payload — failure is non-fatal; sheet will show error state.
    VerificationQrPayload? ownQr;
    try {
      ownQr = await service.generateOwnVerificationQrPayload(
        userId: currentUserId,
        deviceId: currentDeviceId,
      );
    } catch (_) {}

    // Load verification info if not provided.
    IdentityVerificationInfo? info = verificationInfo;
    if (info == null) {
      try {
        info = await service.getVerificationInfo(
          currentUserId: currentUserId,
          currentDeviceId: currentDeviceId,
          targetUserId: targetUserId,
          targetDeviceId: targetDeviceId,
        );
      } catch (_) {}
    }

    if (!context.mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => IdentityVerificationSheet._(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        targetUserId: targetUserId,
        targetDeviceId: targetDeviceId,
        verificationInfo: info ??
            IdentityVerificationInfo(
              currentUserId: currentUserId,
              targetUserId: targetUserId,
              targetDeviceId: targetDeviceId,
              trustState: IdentityTrustState.unavailable,
              localFingerprint: '',
              errorMessage: 'Verification information is unavailable.',
            ),
        ownQrPayload: ownQr,
        verificationService: service,
      ),
    );
  }

  @override
  State<IdentityVerificationSheet> createState() =>
      _IdentityVerificationSheetState();
}

class _IdentityVerificationSheetState
    extends State<IdentityVerificationSheet> {
  late IdentityVerificationInfo _info;
  bool _isActing = false;
  String? _actionError;
  String? _actionSuccess;

  @override
  void initState() {
    super.initState();
    _info = widget.verificationInfo;
  }

  // ── Action: Mark as verified manually ──────────────────────────────────────

  Future<void> _markAsVerified() async {
    final remoteEd = _info.remoteFingerprint != null
        ? _resolveRemoteEd25519()
        : null;
    final remoteCurve = _info.remoteFingerprint != null
        ? _resolveRemoteCurve25519()
        : null;

    if (remoteEd == null || remoteCurve == null) {
      setState(() {
        _actionError = 'Remote identity keys are not available for verification.';
      });
      return;
    }

    setState(() {
      _isActing = true;
      _actionError = null;
      _actionSuccess = null;
    });

    try {
      await widget.verificationService.verifySafetyNumberManually(
        currentUserId: widget.currentUserId,
        targetUserId: widget.targetUserId,
        targetDeviceId: widget.targetDeviceId,
        targetEd25519Key: remoteEd,
        targetCurve25519Key: remoteCurve,
      );
      // Reload info
      final updated = await widget.verificationService.getVerificationInfo(
        currentUserId: widget.currentUserId,
        currentDeviceId: widget.currentDeviceId,
        targetUserId: widget.targetUserId,
        targetDeviceId: widget.targetDeviceId,
      );
      if (mounted) {
        setState(() {
          _info = updated;
          _actionSuccess = 'Identity verified successfully.';
          _isActing = false;
        });
      }
    } on VerificationIdentityMismatchException catch (e) {
      if (mounted) {
        setState(() {
          _actionError =
              '⚠ Security Warning: Identity keys changed!\n${e.message}';
          _isActing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _actionError = 'Verification failed. Please try again.';
          _isActing = false;
        });
      }
    }
  }

  Future<void> _removeVerification() async {
    setState(() {
      _isActing = true;
      _actionError = null;
      _actionSuccess = null;
    });
    try {
      await widget.verificationService.unverifyIdentity(
        currentUserId: widget.currentUserId,
        targetUserId: widget.targetUserId,
      );
      final updated = await widget.verificationService.getVerificationInfo(
        currentUserId: widget.currentUserId,
        currentDeviceId: widget.currentDeviceId,
        targetUserId: widget.targetUserId,
        targetDeviceId: widget.targetDeviceId,
      );
      if (mounted) {
        setState(() {
          _info = updated;
          _actionSuccess = 'Verification removed.';
          _isActing = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _actionError = 'Failed to remove verification.';
          _isActing = false;
        });
      }
    }
  }

  // ── Helpers ─────────────────────────────────────────────────────────────────

  String? _resolveRemoteEd25519() =>
      _info.verifiedRecord?.ed25519Key ??
      _info.presentedEd25519Key;

  String? _resolveRemoteCurve25519() =>
      _info.verifiedRecord?.curve25519Key;

  void _copyToClipboard(BuildContext context, String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '$label copied to clipboard',
          style: GoogleFonts.outfit(fontSize: 13.5),
        ),
        duration: const Duration(seconds: 2),
        backgroundColor: AppColors.navy,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final state = _info.trustState;

    return DraggableScrollableSheet(
      initialChildSize: 0.92,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (ctx, scrollController) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.glassSheetDark
                    : AppColors.lightSheet,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(
                  top: BorderSide(
                    color: isDark
                        ? AppColors.glassBorderDark
                        : AppColors.lightBorder,
                    width: 1,
                  ),
                ),
              ),
              child: ListView(
                controller: scrollController,
                padding:
                    const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  // ── Drag handle
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(top: 8, bottom: 20),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.18)
                            : Colors.black.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // ── Trust state header
                  _TrustStateHeader(state: state, isDark: isDark),
                  const SizedBox(height: 20),

                  // ── Identity-changed warning banner
                  if (state == IdentityTrustState.identityChanged) ...[
                    _IdentityChangedBanner(info: _info, isDark: isDark),
                    const SizedBox(height: 16),
                  ],

                  // ── Action feedback
                  if (_actionSuccess != null) ...[
                    _FeedbackBanner(
                      text: _actionSuccess!,
                      isError: false,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_actionError != null) ...[
                    _FeedbackBanner(
                      text: _actionError!,
                      isError: true,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 12),
                  ],

                  // ── QR Code section (own identity to share)
                  _SectionLabel(
                    label: 'Your Verification QR',
                    isDark: isDark,
                  ),
                  const SizedBox(height: 10),
                  _QrSection(
                    qrPayload: widget.ownQrPayload,
                    isDark: isDark,
                    onCopy: (ctx) => _copyToClipboard(
                      ctx,
                      widget.ownQrPayload?.toEncodedString() ?? '',
                      'QR data',
                    ),
                  ),
                  const SizedBox(height: 20),

                  // ── Combined Safety Number
                  if (_info.combinedSafetyNumber != null) ...[
                    _SectionLabel(
                      label: 'Safety Number',
                      isDark: isDark,
                    ),
                    const SizedBox(height: 8),
                    _SafetyNumberCard(
                      hexDigest: _info.combinedSafetyNumber!,
                      isDark: isDark,
                      onCopy: (ctx) => _copyToClipboard(
                        ctx,
                        IdentityFingerprintService.formatNumericSafetyNumber(
                            _info.combinedSafetyNumber!),
                        'Safety Number',
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],

                  // ── Fingerprint comparison
                  _SectionLabel(
                    label: 'Fingerprints',
                    isDark: isDark,
                  ),
                  const SizedBox(height: 8),
                  _FingerprintRow(
                    label: 'Your device',
                    fingerprint: _info.localFingerprint,
                    isDark: isDark,
                    onCopy: (ctx) => _copyToClipboard(
                      ctx,
                      IdentityFingerprintService.formatHexFingerprint(
                          _info.localFingerprint),
                      'Your fingerprint',
                    ),
                  ),
                  if (_info.remoteFingerprint != null) ...[
                    const SizedBox(height: 8),
                    _FingerprintRow(
                      label: widget.targetUserId,
                      fingerprint: _info.remoteFingerprint!,
                      isDark: isDark,
                      highlight: state == IdentityTrustState.identityChanged,
                      onCopy: (ctx) => _copyToClipboard(
                        ctx,
                        IdentityFingerprintService.formatHexFingerprint(
                            _info.remoteFingerprint!),
                        'Their fingerprint',
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),

                  // ── Verification action button
                  _VerificationActionButton(
                    state: state,
                    isActing: _isActing,
                    isDark: isDark,
                    onVerify: _markAsVerified,
                    onUnverify: _removeVerification,
                  ),
                  const SizedBox(height: 12),

                  // ── Explanation text
                  _ExplanationText(state: state, isDark: isDark),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── Trust State Header ─────────────────────────────────────────────────────────

class _TrustStateHeader extends StatelessWidget {
  const _TrustStateHeader({required this.state, required this.isDark});
  final IdentityTrustState state;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final config = _headerConfig(state);
    return Column(
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: config.color.withValues(alpha: 0.14),
            border: Border.all(
              color: config.color.withValues(alpha: 0.4),
              width: 1.5,
            ),
          ),
          child: Icon(config.icon, size: 26, color: config.color),
        ),
        const SizedBox(height: 10),
        Text(
          config.title,
          style: GoogleFonts.outfit(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: config.color,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          config.subtitle,
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: 12.5,
            color: isDark ? AppColors.muted : AppColors.lightTextMuted,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  _HeaderConfig _headerConfig(IdentityTrustState state) {
    switch (state) {
      case IdentityTrustState.verified:
        return _HeaderConfig(
          icon: Icons.verified_rounded,
          color: AppColors.pastelMint,
          title: 'Identity Verified',
          subtitle: 'You have independently verified this person\'s\ncryptographic identity.',
        );
      case IdentityTrustState.identityChanged:
        return _HeaderConfig(
          icon: Icons.warning_amber_rounded,
          color: const Color(0xFFEF4444),
          title: 'Identity Changed',
          subtitle: 'This person\'s cryptographic keys have changed\nsince your last verification.',
        );
      case IdentityTrustState.unverified:
        return _HeaderConfig(
          icon: Icons.lock_rounded,
          color: AppColors.sky,
          title: 'Encrypted · Not Verified',
          subtitle: 'Messages are E2EE. Verify this person\'s identity\nout-of-band to confirm their keys.',
        );
      case IdentityTrustState.unavailable:
        return _HeaderConfig(
          icon: Icons.help_outline_rounded,
          color: AppColors.muted,
          title: 'Verification Unavailable',
          subtitle: 'Verification information could not be loaded.\nCheck your connection and try again.',
        );
    }
  }
}

class _HeaderConfig {
  const _HeaderConfig({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
}

// ── Identity Changed Banner ────────────────────────────────────────────────────

class _IdentityChangedBanner extends StatelessWidget {
  const _IdentityChangedBanner({required this.info, required this.isDark});
  final IdentityVerificationInfo info;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEF4444).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFEF4444).withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.shield_outlined,
                  size: 15, color: Color(0xFFEF4444)),
              const SizedBox(width: 6),
              Text(
                'Security Warning',
                style: GoogleFonts.outfit(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFFEF4444),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'The cryptographic keys for ${info.targetUserId} have changed '
            'since your last verification. This may indicate a device change, '
            'account reinstall, or a security threat.\n\n'
            'Do NOT verify until you can confirm this change out-of-band.',
            style: GoogleFonts.outfit(
              fontSize: 12,
              color: const Color(0xFFEF4444),
              height: 1.5,
            ),
          ),
          if (info.expectedEd25519Key != null &&
              info.presentedEd25519Key != null) ...[
            const SizedBox(height: 10),
            _KeyDiff(
              label: 'Expected Ed25519',
              value: info.expectedEd25519Key!,
            ),
            const SizedBox(height: 4),
            _KeyDiff(
              label: 'Presented Ed25519',
              value: info.presentedEd25519Key!,
              isNew: true,
            ),
          ],
        ],
      ),
    );
  }
}

class _KeyDiff extends StatelessWidget {
  const _KeyDiff({required this.label, required this.value, this.isNew = false});
  final String label;
  final String value;
  final bool isNew;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.outfit(
            fontSize: 10,
            color: const Color(0xFFEF4444).withValues(alpha: 0.7),
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          value.length > 32 ? '${value.substring(0, 32)}…' : value,
          style: GoogleFonts.sourceCodePro(
            fontSize: 10,
            color: isNew
                ? const Color(0xFFEF4444)
                : const Color(0xFFEF4444).withValues(alpha: 0.6),
          ),
        ),
      ],
    );
  }
}

// ── QR Section ─────────────────────────────────────────────────────────────────

class _QrSection extends StatelessWidget {
  const _QrSection({
    required this.qrPayload,
    required this.isDark,
    required this.onCopy,
  });
  final VerificationQrPayload? qrPayload;
  final bool isDark;
  final void Function(BuildContext) onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.glassCardDark : AppColors.lightCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.glassBorderDark : AppColors.lightBorder,
          width: 0.9,
        ),
      ),
      child: Column(
        children: [
          if (qrPayload == null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'QR code unavailable.\nCrypto account may not be initialized.',
                textAlign: TextAlign.center,
                style: GoogleFonts.outfit(
                  fontSize: 13,
                  color: isDark ? AppColors.muted : AppColors.lightTextMuted,
                ),
              ),
            )
          else
            SizedBox(
              width: 180,
              height: 180,
              child: CustomPaint(
                painter: _QrPainter(
                  data: qrPayload!.toEncodedString(),
                  isDark: isDark,
                ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            'Share this QR with ${_shortId()} to let them verify your identity.',
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              fontSize: 11.5,
              color: isDark ? AppColors.muted : AppColors.lightTextMuted,
            ),
          ),
          if (qrPayload != null) ...[
            const SizedBox(height: 10),
            GestureDetector(
              onTap: () => onCopy(context),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.sky.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.sky.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.copy_rounded,
                        size: 13, color: AppColors.sky),
                    const SizedBox(width: 5),
                    Text(
                      'Copy QR data',
                      style: GoogleFonts.outfit(
                        fontSize: 12,
                        color: AppColors.sky,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _shortId() => 'your contact';
}

// ── Safety Number Card ─────────────────────────────────────────────────────────

class _SafetyNumberCard extends StatelessWidget {
  const _SafetyNumberCard({
    required this.hexDigest,
    required this.isDark,
    required this.onCopy,
  });
  final String hexDigest;
  final bool isDark;
  final void Function(BuildContext) onCopy;

  @override
  Widget build(BuildContext context) {
    final numeric =
        IdentityFingerprintService.formatNumericSafetyNumber(hexDigest);
    final groups = numeric.split(' ');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.sky.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.sky.withValues(alpha: 0.2),
          width: 0.9,
        ),
      ),
      child: Column(
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: groups
                .map(
                  (g) => Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.sky.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      g,
                      style: GoogleFonts.sourceCodePro(
                        fontSize: 13,
                        color: isDark ? AppColors.paper : AppColors.lightTextMain,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () => onCopy(context),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.copy_rounded,
                    size: 12, color: AppColors.sky.withValues(alpha: 0.7)),
                const SizedBox(width: 4),
                Text(
                  'Copy Safety Number',
                  style: GoogleFonts.outfit(
                    fontSize: 11.5,
                    color: AppColors.sky.withValues(alpha: 0.7),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Fingerprint Row ────────────────────────────────────────────────────────────

class _FingerprintRow extends StatelessWidget {
  const _FingerprintRow({
    required this.label,
    required this.fingerprint,
    required this.isDark,
    required this.onCopy,
    this.highlight = false,
  });
  final String label;
  final String fingerprint;
  final bool isDark;
  final bool highlight;
  final void Function(BuildContext) onCopy;

  @override
  Widget build(BuildContext context) {
    final formatted =
        IdentityFingerprintService.formatHexFingerprint(fingerprint);
    final borderColor = highlight
        ? const Color(0xFFEF4444).withValues(alpha: 0.5)
        : (isDark ? AppColors.glassBorderDark : AppColors.lightBorder);
    final bgColor = highlight
        ? const Color(0xFFEF4444).withValues(alpha: 0.06)
        : (isDark ? AppColors.glassCardDark : AppColors.lightCard);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: 0.9),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.outfit(
                    fontSize: 11,
                    color: isDark ? AppColors.muted : AppColors.lightTextMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  formatted,
                  style: GoogleFonts.sourceCodePro(
                    fontSize: 11.5,
                    color: highlight
                        ? const Color(0xFFEF4444)
                        : (isDark ? AppColors.paper : AppColors.lightTextMain),
                    letterSpacing: 0.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => onCopy(context),
            child: Icon(
              Icons.copy_rounded,
              size: 16,
              color: isDark ? AppColors.muted : AppColors.lightTextMuted,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Verification Action Button ─────────────────────────────────────────────────

class _VerificationActionButton extends StatelessWidget {
  const _VerificationActionButton({
    required this.state,
    required this.isActing,
    required this.isDark,
    required this.onVerify,
    required this.onUnverify,
  });
  final IdentityTrustState state;
  final bool isActing;
  final bool isDark;
  final VoidCallback onVerify;
  final VoidCallback onUnverify;

  @override
  Widget build(BuildContext context) {
    if (state == IdentityTrustState.unavailable) {
      return const SizedBox.shrink();
    }

    final isVerified = state == IdentityTrustState.verified;
    final isChanged = state == IdentityTrustState.identityChanged;

    final label = isVerified
        ? 'Remove Verification'
        : (isChanged ? 'Identity Changed — Do Not Verify' : 'Mark as Verified');

    final color = isVerified
        ? AppColors.muted
        : (isChanged ? const Color(0xFFEF4444) : AppColors.sky);

    return SizedBox(
      width: double.infinity,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: (!isVerified && !isChanged)
              ? const LinearGradient(
                  colors: [AppColors.sky, AppColors.skyDeep],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : null,
          color: (isVerified || isChanged)
              ? color.withValues(alpha: 0.1)
              : null,
          border: (isVerified || isChanged)
              ? Border.all(color: color.withValues(alpha: 0.3))
              : null,
          boxShadow: (!isVerified && !isChanged)
              ? [
                  BoxShadow(
                    color: AppColors.sky.withValues(alpha: 0.3),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: isActing || isChanged
                ? null
                : (isVerified ? onUnverify : onVerify),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: isActing
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: color,
                        ),
                      )
                    : Text(
                        label,
                        style: GoogleFonts.outfit(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: isVerified || isChanged
                              ? color
                              : Colors.white,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Explanation Text ───────────────────────────────────────────────────────────

class _ExplanationText extends StatelessWidget {
  const _ExplanationText({required this.state, required this.isDark});
  final IdentityTrustState state;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final text = _text(state);
    return Text(
      text,
      textAlign: TextAlign.center,
      style: GoogleFonts.outfit(
        fontSize: 11.5,
        color: isDark ? AppColors.muted : AppColors.lightTextMuted,
        height: 1.5,
      ),
    );
  }

  String _text(IdentityTrustState state) {
    switch (state) {
      case IdentityTrustState.verified:
        return 'This identity has been independently verified. '
            'If you remove verification, it returns to unverified status.';
      case IdentityTrustState.identityChanged:
        return 'Never mark as verified after an unexpected identity change. '
            'Contact the other person through a different channel to confirm.';
      case IdentityTrustState.unverified:
        return 'Compare the Safety Number above with the other person in real life '
            'or via a trusted channel. If they match, tap "Mark as Verified".';
      case IdentityTrustState.unavailable:
        return 'Verification requires a connected, initialized cryptographic account.';
    }
  }
}

// ── Section Label ──────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label, required this.isDark});
  final String label;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Text(
      label.toUpperCase(),
      style: GoogleFonts.outfit(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.1,
        color: isDark ? AppColors.muted : AppColors.lightTextMuted,
      ),
    );
  }
}

// ── Feedback Banner ────────────────────────────────────────────────────────────

class _FeedbackBanner extends StatelessWidget {
  const _FeedbackBanner({
    required this.text,
    required this.isError,
    required this.isDark,
  });
  final String text;
  final bool isError;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final color =
        isError ? const Color(0xFFEF4444) : AppColors.pastelMint;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.28), width: 0.9),
      ),
      child: Text(
        text,
        style: GoogleFonts.outfit(
          fontSize: 12.5,
          color: color,
          height: 1.5,
        ),
      ),
    );
  }
}

// ── QR CustomPainter ───────────────────────────────────────────────────────────

class _QrPainter extends CustomPainter {
  _QrPainter({required this.data, required this.isDark});

  final String data;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    QrImage qrImage;
    try {
      final qrCode = QrCode.fromData(
        data: data,
        errorCorrectLevel: QrErrorCorrectLevel.M,
      );
      qrImage = QrImage(qrCode);
    } catch (_) {
      // If QR generation fails, draw an error placeholder.
      final paint = Paint()
        ..color = const Color(0xFFEF4444).withValues(alpha: 0.3);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, size.width, size.height),
          const Radius.circular(8),
        ),
        paint,
      );
      return;
    }

    final moduleCount = qrImage.moduleCount;
    final cellSize = size.width / moduleCount;
    final quietZone = math.max(cellSize * 2, 8.0);
    final drawArea =
        Rect.fromLTWH(quietZone, quietZone, size.width - quietZone * 2,
            size.height - quietZone * 2);
    final drawCellSize = drawArea.width / moduleCount;

    // Background
    final bgPaint = Paint()
      ..color = isDark ? const Color(0xFFFFFFFF) : const Color(0xFFFFFFFF);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, size.height),
        const Radius.circular(10),
      ),
      bgPaint,
    );

    // Modules
    final modulePaint = Paint()..color = const Color(0xFF0F172A);

    for (int x = 0; x < moduleCount; x++) {
      for (int y = 0; y < moduleCount; y++) {
        if (qrImage.isDark(y, x)) {
          final left = drawArea.left + x * drawCellSize;
          final top = drawArea.top + y * drawCellSize;
          canvas.drawRect(
            Rect.fromLTWH(left, top, drawCellSize, drawCellSize),
            modulePaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) =>
      oldDelegate.data != data || oldDelegate.isDark != isDark;
}
