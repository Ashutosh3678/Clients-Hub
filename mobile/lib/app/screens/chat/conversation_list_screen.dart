import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../models/group_chat.dart';
import '../../models/local_conversation.dart';
import '../../providers/chat_provider.dart';
import '../../routes/smooth_page_route.dart';
import '../../services/photographer_service.dart';
import '../../utils/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/shimmer_loading.dart';
import '../../widgets/studio_app_bar.dart';
import '../../widgets/uiverse_search_bar.dart';
import 'chat_screen.dart';
import '../../utils/title_case_formatter.dart';

/// Phase 4G — ConversationListScreen
///
/// Displays persisted E2EE conversations, integrated with [ChatProvider].
/// Follows the existing Clients Hub UI/UX design language.
class ConversationListScreen extends StatefulWidget {
  const ConversationListScreen({super.key});

  @override
  State<ConversationListScreen> createState() => _ConversationListScreenState();
}

class _ConversationListScreenState extends State<ConversationListScreen>
    with AutomaticKeepAliveClientMixin {
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final chat = context.watch<ChatProvider>();
    final convs = chat.conversations;
    final isDark = context.isDark;

    final filtered = _searchQuery.isEmpty
        ? convs
        : convs
            .where((c) =>
                c.remoteUserId.toLowerCase().contains(_searchQuery.toLowerCase()))
            .toList();

    return Scaffold(
      backgroundColor: AppColors.scaffoldBackground(context),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // ── New Group ──────────────────────────────────────────────
          FloatingActionButton.extended(
            heroTag: 'fab_group',
            onPressed: () => _showCreateGroupSheet(context),
            backgroundColor: AppColors.sky,
            icon: const Icon(Icons.group_add_rounded, color: Colors.white, size: 20),
            label: Text(
              'New Group',
              style: GoogleFonts.outfit(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 10),
          // ── New 1:1 Message ────────────────────────────────────────
          FloatingActionButton.extended(
            heroTag: 'fab_message',
            onPressed: () => _showNewMessageSheet(context),
            backgroundColor: AppColors.gold,
            icon: const Icon(Icons.edit_rounded, color: Colors.white, size: 20),
            label: Text(
              'New Message',
              style: GoogleFonts.outfit(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          StudioAppBar(
            title: 'Messages',
            showNotificationBell: false,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: UiverseSearchBar(
              controller: _searchController,
              hintText: 'Search conversations…',
              onChanged: (q) => setState(() => _searchQuery = q),
            ),
          ),
          Expanded(
            child: _buildBody(context, chat, filtered, isDark),
          ),
        ],
      ),
    );
  }

  /// Shows a bottom sheet to start a new 1:1 encrypted conversation.
  /// The user enters the recipient's User ID.
  void _showNewMessageSheet(BuildContext context) {
    final recipientCtrl = TextEditingController();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = ctx.isDark;
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: isDark ? AppColors.glassSheetDark : AppColors.lightSheet,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border(
                top: BorderSide(
                  color: isDark ? AppColors.glassBorderDark : AppColors.lightBorder,
                  width: 1,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.18)
                          : Colors.black.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.sky.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.chat_bubble_rounded, color: AppColors.sky, size: 18),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'New Message',
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: ctx.textMain,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Enter a username or studio name to start chatting.',
                  style: GoogleFonts.outfit(fontSize: 12.5, color: ctx.textMuted),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: recipientCtrl,
                  autofocus: true,
                  style: GoogleFonts.outfit(color: ctx.textMain),
                  decoration: InputDecoration(
                    labelText: 'Username or Studio',
                    hintText: 'e.g. username or studio name',
                    prefixIcon: Icon(Icons.person_rounded, color: ctx.textMuted, size: 20),
                    labelStyle: GoogleFonts.outfit(color: ctx.textMuted),
                    filled: true,
                    fillColor: isDark ? AppColors.glassInnerDark : AppColors.lightInputFill,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.gold,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 18),
                    onPressed: () async {
                      final input = recipientCtrl.text.trim();
                      if (input.isEmpty) return;

                      final auth = context.read<ChatProvider>();
                      final match = PhotographerService.preloadedPhotographers
                          .where((p) =>
                              p.id == input ||
                              p.username.toLowerCase() == input.toLowerCase() ||
                              p.studioName.toLowerCase() == input.toLowerCase())
                          .firstOrNull;

                      final recipientId = match?.id ?? input;
                      final displayName = match?.displayName ?? input;

                      final LocalConversation conv;
                      try {
                        conv = await auth.getOrCreateDirectConversation(
                          recipientUserId: recipientId,
                          fallbackDisplayName: displayName,
                        );
                      } on SecureChatUnavailableException catch (e) {
                        if (ctx.mounted) AppSnackBar.error(ctx, e.message);
                        return;
                      } catch (_) {
                        if (ctx.mounted) {
                          AppSnackBar.error(ctx, "Couldn't start this chat. Please try again.");
                        }
                        return;
                      }

                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                      if (!context.mounted) return;
                      Navigator.of(context).push(
                        SmoothPageRoute(builder: (_) => ChatScreen(conversation: conv)),
                      );
                    },
                    label: Text(
                      'Open Chat',
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showCreateGroupSheet(BuildContext context) {
    final nameCtrl = TextEditingController();
    final membersCtrl = TextEditingController();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = ctx.isDark;
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: isDark ? AppColors.glassSheetDark : AppColors.lightSheet,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border(
                top: BorderSide(
                  color: isDark ? AppColors.glassBorderDark : AppColors.lightBorder,
                  width: 1,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.18)
                          : Colors.black.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Text(
                  'New Group',
                  style: GoogleFonts.outfit(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: ctx.textMain,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Create a group to collaborate with your team.',
                  style: GoogleFonts.outfit(
                    fontSize: 12.5,
                    color: ctx.textMuted,
                  ),
                ),
                const SizedBox(height: 18),
                TextField(
                  inputFormatters: const [TitleCaseTextFormatter()],
                  textCapitalization: TextCapitalization.words,
                  controller: nameCtrl,
                  style: GoogleFonts.outfit(color: ctx.textMain),
                  decoration: InputDecoration(
                    labelText: 'Group Name',
                    hintText: 'e.g. Wedding Crew',
                    labelStyle: GoogleFonts.outfit(color: ctx.textMuted),
                    filled: true,
                    fillColor: isDark ? AppColors.glassInnerDark : AppColors.lightInputFill,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: membersCtrl,
                  style: GoogleFonts.outfit(color: ctx.textMain),
                  decoration: InputDecoration(
                    labelText: 'Member Usernames (comma separated)',
                    hintText: 'e.g. yuva, rahul, ash',
                    labelStyle: GoogleFonts.outfit(color: ctx.textMuted),
                    filled: true,
                    fillColor: isDark ? AppColors.glassInnerDark : AppColors.lightInputFill,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.sky,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () async {
                      final name = nameCtrl.text.trim();
                      if (name.isEmpty) return;
                      final memberIds = membersCtrl.text
                          .split(',')
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .toList();

                      final members = memberIds.map((uid) {
                        return GroupMember(
                          userId: uid,
                          deviceId: '${uid}_d1',
                          role: GroupMemberRole.member,
                          joinedAt: DateTime.now().toUtc(),
                        );
                      }).toList();

                      Navigator.pop(ctx);
                      try {
                        await context.read<ChatProvider>().createGroup(
                              name: name,
                              initialMembers: members,
                            );
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Failed to create group: $e')),
                          );
                        }
                      }
                    },
                    child: Text(
                      'Create Group',
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    ChatProvider chat,
    List<LocalConversation> convs,
    bool isDark,
  ) {
    if (chat.conversationsLoading) {
      return ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: 5,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, _) => const ShimmerBox(
          width: double.infinity,
          height: 76,
          borderRadius: 18,
        ),
      );
    }

    if (chat.conversationsError != null) {
      return _ErrorState(
        message: chat.conversationsError!,
        onRetry: () => chat.loadConversations(),
      );
    }

    if (convs.isEmpty) {
      return _EmptyState(isDark: isDark);
    }

    return RefreshIndicator(
      color: AppColors.sky,
      backgroundColor: isDark ? AppColors.slate : AppColors.lightCard,
      onRefresh: () => chat.loadConversations(),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
        itemCount: convs.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, i) {
          final conv = convs[i];
          return _ConversationTile(
            conversation: conv,
            preview: chat.lastMessagePreview(conv.conversationId),
            unreadCount: chat.unreadCount(conv.conversationId),
            isDark: isDark,
            onTap: () {
              chat.markConversationRead(conv.conversationId);
              Navigator.of(context).push(
                SmoothPageRoute(
                  builder: (_) => ChatScreen(
                    conversation: conv,
                  ),
                ),
              );
            },
            onLongPress: () => _showConversationActions(context, conv, chat),
          );
        },
      ),
    );
  }

  void _showConversationActions(
    BuildContext context,
    LocalConversation conv,
    ChatProvider chat,
  ) {
    final isDark = context.isDark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: isDark ? AppColors.glassCardDark : AppColors.lightCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(
                  Icons.cleaning_services_outlined,
                  color: Color(0xFFF59E0B),
                ),
                title: Text(
                  'Clear chat',
                  style: GoogleFonts.outfit(
                    color: ctx.textMain,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  'Remove messages from this device only',
                  style: GoogleFonts.outfit(fontSize: 12, color: ctx.textMuted),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await chat.clearChat(conv.conversationId);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: Color(0xFFEF4444),
                ),
                title: Text(
                  'Delete chat',
                  style: GoogleFonts.outfit(
                    color: const Color(0xFFEF4444),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  'Remove this conversation and its messages',
                  style: GoogleFonts.outfit(fontSize: 12, color: ctx.textMuted),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await chat.deleteConversation(conv.conversationId);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Conversation Tile ──────────────────────────────────────────────────────────

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    required this.conversation,
    required this.isDark,
    required this.onTap,
    this.onLongPress,
    this.preview,
    this.unreadCount = 0,
  });

  final LocalConversation conversation;
  final String? preview;
  final int unreadCount;
  final bool isDark;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final hasUnread = unreadCount > 0;
    final lastAt = conversation.lastMessageAt ?? conversation.updatedAt;
    final chat = context.read<ChatProvider>();
    final displayName = conversation.isGroup
        ? (conversation.groupName ?? 'Group')
        : (conversation.remoteUsername?.isNotEmpty == true
            ? conversation.remoteUsername!
            : (chat.getDisplayName(conversation.remoteUserId) ??
                conversation.remoteUserId));

    String? logoUrl;
    if (!conversation.isGroup) {
      for (final p in PhotographerService.preloadedPhotographers) {
        if (p.id == conversation.remoteUserId ||
            p.username.toLowerCase() == conversation.remoteUserId.toLowerCase() ||
            (conversation.remoteUsername != null &&
                (p.displayName.toLowerCase() == conversation.remoteUsername!.toLowerCase() ||
                 p.username.toLowerCase() == conversation.remoteUsername!.toLowerCase()))) {
          if (p.logoUrl.isNotEmpty) logoUrl = p.logoUrl;
          break;
        }
      }
    }

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          color: isDark ? AppColors.glassCardDark : AppColors.lightCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: hasUnread
                ? AppColors.sky.withValues(alpha: isDark ? 0.55 : 0.45)
                : (isDark
                    ? AppColors.glassBorderDark
                    : AppColors.lightBorder),
            width: hasUnread ? 1.3 : 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.28)
                  : const Color(0x0A0F172A),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
            if (hasUnread)
              BoxShadow(
                color: AppColors.sky.withValues(alpha: 0.14),
                blurRadius: 16,
                offset: const Offset(0, 2),
              ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              conversation.isGroup
                  ? Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.sky.withValues(alpha: 0.15),
                        border: Border.all(
                          color: AppColors.sky.withValues(alpha: 0.4),
                          width: 1.2,
                        ),
                      ),
                      child: const Icon(
                        Icons.groups_rounded,
                        color: AppColors.sky,
                        size: 24,
                      ),
                    )
                  : _InitialsAvatar(
                      userId: displayName,
                      size: 46,
                      logoUrl: logoUrl,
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
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.outfit(
                              fontSize: 15,
                              fontWeight: hasUnread
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: context.textMain,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _formatRelativeTime(lastAt),
                          style: GoogleFonts.outfit(
                            fontSize: 11.5,
                            color: hasUnread
                                ? AppColors.sky
                                : context.textMuted,
                            fontWeight: hasUnread
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preview != null && preview!.isNotEmpty
                                ? preview!
                                : 'No messages yet',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.outfit(
                              fontSize: 13,
                              color: context.textMuted,
                              fontWeight: hasUnread
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (hasUnread) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2.5),
                            decoration: BoxDecoration(
                              color: AppColors.sky,
                              borderRadius: BorderRadius.circular(99),
                              boxShadow: [
                                BoxShadow(
                                  color:
                                      AppColors.sky.withValues(alpha: 0.5),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                            child: Text(
                              unreadCount > 99 ? '99+' : '$unreadCount',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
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

  static String _formatRelativeTime(DateTime time) {
    final now = DateTime.now();
    final diff = now.difference(time);
    if (diff.inDays == 0) {
      final hour = time.hour.toString().padLeft(2, '0');
      final min = time.minute.toString().padLeft(2, '0');
      return '$hour:$min';
    } else if (diff.inDays == 1) {
      return 'Yesterday';
    } else if (diff.inDays < 7) {
      const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return days[time.weekday - 1];
    } else {
      return '${time.day}/${time.month}/${time.year % 100}';
    }
  }
}

// ── Initials Avatar ────────────────────────────────────────────────────────────

/// A circular avatar displaying the first character of [userId],
/// styled to match the existing [ProfileAvatar] design.
class _InitialsAvatar extends StatelessWidget {
  const _InitialsAvatar({required this.userId, this.size = 42, this.logoUrl});

  final String userId;
  final double size;
  final String? logoUrl;

  @override
  Widget build(BuildContext context) {
    if (logoUrl != null && logoUrl!.trim().isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.3),
        child: Image.network(
          logoUrl!,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildInitials(context),
        ),
      );
    }
    return _buildInitials(context);
  }

  Widget _buildInitials(BuildContext context) {
    final initial =
        userId.isNotEmpty ? userId[0].toUpperCase() : '?';
    final hue = userId.codeUnits.fold(0, (sum, c) => sum + c) % 360;
    final color = HSLColor.fromAHSL(1.0, hue.toDouble(), 0.55, 0.42).toColor();

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.85),
        border: Border.all(
          color: AppColors.sky.withValues(alpha: 0.35),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.35),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Center(
        child: Text(
          initial,
          style: GoogleFonts.outfit(
            fontSize: size * 0.4,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

// ── Empty State ────────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.isDark});
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    AppColors.sky.withValues(alpha: isDark ? 0.22 : 0.14),
                    AppColors.skyDeep.withValues(alpha: isDark ? 0.14 : 0.08),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                border: Border.all(
                  color: AppColors.sky.withValues(alpha: 0.35),
                  width: 1.5,
                ),
              ),
              child: Icon(
                Icons.chat_bubble_outline_rounded,
                size: 34,
                color: AppColors.sky.withValues(alpha: 0.85),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'No conversations yet',
              style: GoogleFonts.outfit(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: context.textMain,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Start a conversation with photographers or clients.',
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 14,
                color: context.textMuted,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Error State ────────────────────────────────────────────────────────────────

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded,
                size: 40, color: context.textMuted),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                  fontSize: 14, color: context.textMuted),
            ),
            const SizedBox(height: 20),
            TextButton(
              onPressed: onRetry,
              child: Text(
                'Retry',
                style: GoogleFonts.outfit(
                  color: AppColors.sky,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Public export of _InitialsAvatar for ChatScreen ───────────────────────────
/// Re-exported so [ChatScreen] can use the same avatar widget.
class ChatInitialsAvatar extends StatelessWidget {
  const ChatInitialsAvatar({super.key, required this.userId, this.size = 42, this.logoUrl});
  final String userId;
  final double size;
  final String? logoUrl;

  @override
  Widget build(BuildContext context) => _InitialsAvatar(userId: userId, size: size, logoUrl: logoUrl);
}
