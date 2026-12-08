import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/encrypted_attachment.dart';
import '../../models/encrypted_location.dart';
import '../../models/local_conversation.dart';
import '../../models/local_message.dart';
import '../../models/photographer_profile.dart';
import '../../models/quoted_message_reference.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_provider.dart';
import '../../services/encrypted_location_service.dart';
import '../../services/photographer_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/google_maps_location_parser.dart';
import '../../utils/image_compression.dart';
import '../../utils/launcher_utils.dart';
import 'conversation_list_screen.dart' show ChatInitialsAvatar;
import 'report_message_sheet.dart';

/// Phase 4G — ChatScreen
///
/// 1:1 E2EE chat screen. All messages are encrypted via
/// [EncryptedChatTransportService] through [ChatProvider]. Plaintext is
/// decrypted in-memory for display only — never persisted in plaintext.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.conversation});

  final LocalConversation conversation;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  bool _isSending = false;
  LocalMessage? _replyingTo;
  LocalMessage? _editingMessage;
  PhotographerProfile? _cachedPhotographer;

  @override
  void initState() {
    super.initState();
    _cachedPhotographer = _findPhotographer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<ChatProvider>().joinConversationRoom(widget.conversation.conversationId);
      }
      if (!widget.conversation.isGroup && _cachedPhotographer == null) {
        final token = context.read<AuthProvider>().token ?? '';
        if (token.isNotEmpty) {
          PhotographerService.preloadIfEmpty(token).then((_) {
            if (mounted) {
              setState(() {
                _cachedPhotographer = _findPhotographer();
              });
            }
          }).catchError((_) {});
        }
      }
      _loadMessages();
      _loadVerificationInfo();
    });
  }

  PhotographerProfile? _findPhotographer() {
    final remoteId = widget.conversation.remoteUserId;
    final remoteName = widget.conversation.remoteUsername;
    for (final p in PhotographerService.preloadedPhotographers) {
      if (p.id == remoteId ||
          p.username.toLowerCase() == remoteId.toLowerCase() ||
          (remoteName != null &&
              (p.displayName.toLowerCase() == remoteName.toLowerCase() ||
               p.username.toLowerCase() == remoteName.toLowerCase()))) {
        return p;
      }
    }
    return null;
  }

  void _showContactProfile() {
    _ContactProfileSheet.show(
      context,
      conversation: widget.conversation,
      photographer: _findPhotographer() ?? _cachedPhotographer,
    );
  }

  Future<void> _loadMessages() async {
    final chat = context.read<ChatProvider>();
    await chat.loadMessages(widget.conversation.conversationId);
    _scrollToBottom();
  }

  Future<void> _loadVerificationInfo() async {
    final chat = context.read<ChatProvider>();
    await chat.loadVerificationInfo(
      widget.conversation.conversationId,
      widget.conversation,
    );
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  final _picker = ImagePicker();
  bool _isPickingAttachment = false;

  Future<void> _sendSelectedLocation(EncryptedLocation location) async {
    if (_isSending) return;
    setState(() => _isSending = true);
    try {
      final chat = context.read<ChatProvider>();
      await chat.sendLocation(
        conversationId: widget.conversation.conversationId,
        recipientUserId: widget.conversation.remoteUserId,
        recipientDeviceId: widget.conversation.remoteDeviceId,
        location: location,
      );
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        AppSnackBar.error(context, 'Could not send location. Please try again.');
      }
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  Future<void> _openLocationPicker() async {
    final chat = context.read<ChatProvider>();
    final token = context.read<AuthProvider>().token ?? '';

    final selected = await showModalBottomSheet<EncryptedLocation>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.isDark ? AppColors.glassCardDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => _ShareLocationSheet(
        locationService: chat.locationService,
        token: token,
      ),
    );

    if (selected != null && mounted) {
      await _sendSelectedLocation(selected);
    }
  }

  Future<void> _pickAndSendMedia(ImageSource source) async {
    if (_isSending || _isPickingAttachment) return;
    try {
      setState(() => _isPickingAttachment = true);
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 80,
      );
      if (file == null) return;
      if (!mounted) return;

      final rawBytes = await file.readAsBytes();
      final bytes = await compressImageToMaxBytes(
        rawBytes,
        maxBytes: 30 * 1024,
      );
      if (!mounted) return;

      final chat = context.read<ChatProvider>();
      final baseName = file.name.isNotEmpty
          ? file.name.replaceAll(RegExp(r'\.[^.]+$'), '')
          : 'photo_${DateTime.now().millisecondsSinceEpoch}';
      final fileName = '$baseName.jpg';
      const mimeType = 'image/jpeg';

      setState(() => _isSending = true);
      await chat.sendAttachment(
        conversationId: widget.conversation.conversationId,
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
        recipientUserId: widget.conversation.remoteUserId,
        recipientDeviceId: widget.conversation.remoteDeviceId,
      );
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to send attachment: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isPickingAttachment = false;
          _isSending = false;
        });
      }
    }
  }

  void _showAttachmentOptions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.isDark ? AppColors.glassCardDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Share Attachment',
                style: GoogleFonts.outfit(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: ctx.textMain,
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: AppColors.sky,
                  child: Icon(Icons.photo_library_rounded, color: Colors.white, size: 20),
                ),
                title: Text('Photo Gallery', style: GoogleFonts.outfit(color: ctx.textMain)),
                subtitle: Text('Choose photos from your device', style: GoogleFonts.outfit(fontSize: 12, color: ctx.textMuted)),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickAndSendMedia(ImageSource.gallery);
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF10B981),
                  child: Icon(Icons.camera_alt_rounded, color: Colors.white, size: 20),
                ),
                title: Text('Camera', style: GoogleFonts.outfit(color: ctx.textMain)),
                subtitle: Text('Take a photo and send', style: GoogleFonts.outfit(fontSize: 12, color: ctx.textMuted)),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickAndSendMedia(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFF59E0B),
                  child: Icon(Icons.location_on_rounded, color: Colors.white, size: 20),
                ),
                title: Text('Share Location', style: GoogleFonts.outfit(color: ctx.textMain)),
                subtitle: Text('Current GPS or custom Google Maps location', style: GoogleFonts.outfit(fontSize: 12, color: ctx.textMuted)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openLocationPicker();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _sendMessage() async {
    final text = _inputController.text.trim();

    if (text.isEmpty || _isSending) return;

    final editing = _editingMessage;
    final replying = _replyingTo;

    setState(() {
      _isSending = true;
      _editingMessage = null;
      _replyingTo = null;
    });
    _inputController.clear();

    try {
      final chat = context.read<ChatProvider>();
      if (editing != null) {
        await chat.editMessage(
          originalMessage: editing,
          newBody: text,
        );
      } else if (replying != null) {
        await chat.sendReply(
          conversationId: widget.conversation.conversationId,
          recipientUserId: widget.conversation.remoteUserId,
          recipientDeviceId: widget.conversation.remoteDeviceId,
          plaintext: text,
          replyToMessage: replying,
        );
      } else {
        final clientMessageId =
            'msg_${DateTime.now().millisecondsSinceEpoch}_${text.hashCode.toUnsigned(32).toRadixString(16)}';
        await chat.sendMessage(
          conversationId: widget.conversation.conversationId,
          plaintext: text,
          recipientUserId: widget.conversation.remoteUserId,
          recipientDeviceId: widget.conversation.remoteDeviceId,
          clientMessageId: clientMessageId,
        );
      }
      _scrollToBottom();
    } catch (e) {
      // A failed send still stays in the thread. Only put the draft back when
      // nothing was recorded (for example, secure chat is not set up yet).
      if (mounted) {
        final recorded = e is MessageNotDeliveredException;
        if (!recorded && _inputController.text.isEmpty) {
          _inputController.text = text;
          _inputController.selection =
              TextSelection.collapsed(offset: text.length);
        }
        final message = e is SecureChatUnavailableException
            ? e.message
            : e is MessageNotDeliveredException
                ? e.message
                : 'Message not sent. Please try again.';
        AppSnackBar.error(context, message);
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  void _showMessageActions(LocalMessage message) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.isDark ? AppColors.glassCardDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 12),
              if (!message.isDeleted) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: ['👍', '❤️', '😂', '😮', '😢', '🙏'].map((emoji) {
                      final chat = context.read<ChatProvider>();
                      final hasReacted = chat.currentUserId != null &&
                          (message.reactions[emoji]?.contains(chat.currentUserId) ?? false);
                      return InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          chat.toggleReaction(message: message, emoji: emoji);
                        },
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: hasReacted
                                ? AppColors.sky.withValues(alpha: 0.25)
                                : Colors.transparent,
                            shape: BoxShape.circle,
                          ),
                          child: Text(emoji, style: const TextStyle(fontSize: 24)),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const Divider(height: 16),
                ListTile(
                  leading: const Icon(Icons.reply_rounded, color: AppColors.sky),
                  title: Text('Reply', style: GoogleFonts.outfit(color: sheetContext.textMain)),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    setState(() {
                      _replyingTo = message;
                      _editingMessage = null;
                    });
                  },
                ),
              ],
              if (message.direction == MessageDirection.outgoing &&
                  !message.isDeleted &&
                  message.attachment == null &&
                  message.location == null)
                ListTile(
                  leading: const Icon(Icons.edit_rounded, color: AppColors.gold),
                  title: Text('Edit Message', style: GoogleFonts.outfit(color: sheetContext.textMain)),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    setState(() {
                      _editingMessage = message;
                      _replyingTo = null;
                      _inputController.text = message.body;
                      _inputController.selection = TextSelection.fromPosition(
                        TextPosition(offset: _inputController.text.length),
                      );
                    });
                  },
                ),
              if (message.direction == MessageDirection.outgoing && !message.isDeleted)
                ListTile(
                  leading: const Icon(Icons.delete_sweep_rounded, color: Color(0xFFEF4444)),
                  title: Text('Delete for Everyone', style: GoogleFonts.outfit(color: const Color(0xFFEF4444))),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    context.read<ChatProvider>().deleteMessageForEveryone(message: message);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: Colors.grey),
                title: Text('Delete for Me', style: GoogleFonts.outfit(color: sheetContext.textMain)),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  context.read<ChatProvider>().deleteMessageForMe(message: message);
                },
              ),
              ListTile(
                leading: const Icon(Icons.flag_outlined, color: Colors.orange),
                title: Text('Report Message', style: GoogleFonts.outfit(color: sheetContext.textMain)),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  ReportMessageSheet.show(
                    context,
                    message: message,
                    conversationId: widget.conversation.conversationId,
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    try {
      context.read<ChatProvider>().leaveConversationRoom(widget.conversation.conversationId);
    } catch (_) {}
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final conv = widget.conversation;

    return Scaffold(
      backgroundColor: AppColors.scaffoldBackground(context),
      resizeToAvoidBottomInset: true,
      appBar: _ChatAppBar(
        remoteUserId: conv.remoteUserId,
        conversation: conv,
        isDark: isDark,
        photographer: _findPhotographer() ?? _cachedPhotographer,
        onProfileTap: _showContactProfile,
      ),
      body: Column(
        children: [
          // Explains up front when secure chat can't work on this phone,
          // instead of messages silently disappearing.
          Selector<ChatProvider, String?>(
            selector: (_, chat) => chat.secureChatError,
            builder: (context, error, _) => error == null
                ? const SizedBox.shrink()
                : Container(
                    key: const ValueKey('secure_chat_error_banner'),
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: isDark ? 0.16 : 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.lock_reset_rounded, color: Colors.redAccent, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            error,
                            style: TextStyle(
                              color: isDark ? Colors.white : const Color(0xFF7F1D1D),
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          Expanded(
            child: Consumer<ChatProvider>(
              builder: (context, chat, _) {
                final msgs =
                    chat.messagesFor(conv.conversationId);
                final isLoading =
                    chat.isMessagesLoading(conv.conversationId);
                final error = chat.messagesError(conv.conversationId);

                // Scroll to bottom whenever messages change.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (msgs.isNotEmpty) _scrollToBottom();
                });

                if (isLoading && msgs.isEmpty) {
                  return const Center(
                    child: CircularProgressIndicator(
                      color: AppColors.sky,
                      strokeWidth: 2,
                    ),
                  );
                }

                if (error != null && msgs.isEmpty) {
                  return _MessageLoadError(message: error, onRetry: _loadMessages);
                }

                if (msgs.isEmpty) {
                  return _EmptyConversation(isDark: isDark);
                }

                return ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  itemCount: msgs.length,
                  itemBuilder: (context, i) {
                    final msg = msgs[i];
                    if (msg.direction == MessageDirection.outgoing) {
                      return _OutgoingBubble(
                        message: msg,
                        isDark: isDark,
                        onRetry: msg.transportState == MessageTransportState.failed
                            ? () => context
                                .read<ChatProvider>()
                                .retryMessage(msg.localId)
                            : null,
                        onAction: () => _showMessageActions(msg),
                      );
                    } else {
                      return _IncomingBubble(
                        message: msg,
                        isDark: isDark,
                        onAction: () => _showMessageActions(msg),
                      );
                    }
                  },
                );
              },
            ),
          ),
          if (_replyingTo != null)
            _ReplyingBanner(
              message: _replyingTo!,
              isDark: isDark,
              onCancel: () => setState(() => _replyingTo = null),
            ),
          if (_editingMessage != null)
            _EditingBanner(
              message: _editingMessage!,
              isDark: isDark,
              onCancel: () {
                setState(() {
                  _editingMessage = null;
                  _inputController.clear();
                });
              },
            ),
          _MessageInputRow(
            controller: _inputController,
            isDark: isDark,
            isSending: _isSending || _isPickingAttachment,
            onSend: _sendMessage,
            onAttach: _showAttachmentOptions,
          ),
        ],
      ),
    );
  }
}

// ── Chat App Bar ───────────────────────────────────────────────────────────────

class _ChatAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _ChatAppBar({
    required this.remoteUserId,
    required this.conversation,
    required this.isDark,
    required this.onProfileTap,
    this.photographer,
  });
  final String remoteUserId;
  final LocalConversation conversation;
  final bool isDark;
  final VoidCallback onProfileTap;
  final PhotographerProfile? photographer;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: preferredSize.height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              IconButton(
                icon: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  color: context.textMain,
                  size: 20,
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: InkWell(
                  onTap: onProfileTap,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    child: Row(
                      children: [
                        conversation.isGroup
                            ? Container(
                                width: 40,
                                height: 40,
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
                                  size: 22,
                                ),
                              )
                            : Consumer<ChatProvider>(
                                builder: (context, chat, _) {
                                  final displayName = conversation.remoteUsername?.isNotEmpty == true
                                      ? conversation.remoteUsername!
                                      : (chat.getDisplayName(remoteUserId) ?? remoteUserId);
                                  return ChatInitialsAvatar(
                                    userId: displayName,
                                    size: 40,
                                    logoUrl: photographer?.logoUrl,
                                  );
                                },
                              ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Consumer<ChatProvider>(
                            builder: (context, chat, _) {
                              final displayName = conversation.isGroup
                                  ? (conversation.groupName ?? 'Group Chat')
                                  : (conversation.remoteUsername?.isNotEmpty == true
                                      ? conversation.remoteUsername!
                                      : (chat.getDisplayName(remoteUserId) ?? remoteUserId));

                              String subtitle;
                              if (conversation.isGroup) {
                                subtitle = 'Tap for group info';
                              } else if (photographer != null && photographer!.displayLocation.isNotEmpty) {
                                subtitle = photographer!.displayLocation;
                              } else {
                                subtitle = 'Tap for contact info';
                              }

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.outfit(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: context.textMain,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.outfit(
                                      fontSize: 11.5,
                                      color: context.textMuted,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert_rounded,
                  color: context.textMuted,
                  size: 22,
                ),
                tooltip: 'Chat options',
                color: context.isDark ? AppColors.glassCardDark : AppColors.lightCard,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                onSelected: (value) async {
                  if (value == 'info') {
                    onProfileTap();
                  } else if (value == 'clear') {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: ctx.isDark
                            ? AppColors.glassCardDark
                            : AppColors.lightCard,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                        title: Text(
                          'Clear this chat?',
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.w700,
                            color: ctx.textMain,
                          ),
                        ),
                        content: Text(
                          'Messages will be cleared from this device. Previous chats remain preserved until you clear them.',
                          style: GoogleFonts.outfit(color: ctx.textMuted),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: Text(
                              'Cancel',
                              style: GoogleFonts.outfit(color: ctx.textMuted),
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: Text(
                              'Clear chat',
                              style: GoogleFonts.outfit(
                                color: const Color(0xFFEF4444),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true && context.mounted) {
                      await context.read<ChatProvider>().clearChat(
                        conversation.conversationId,
                      );
                    }
                  }
                },
                itemBuilder: (ctx) => [
                  PopupMenuItem(
                    value: 'info',
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: ctx.textMain,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          conversation.isGroup ? 'Group info' : 'View contact',
                          style: GoogleFonts.outfit(color: ctx.textMain),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'clear',
                    child: Row(
                      children: [
                        const Icon(
                          Icons.cleaning_services_outlined,
                          size: 18,
                          color: Color(0xFFEF4444),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Clear chat',
                          style: GoogleFonts.outfit(
                            color: const Color(0xFFEF4444),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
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

// ── Outgoing Bubble ────────────────────────────────────────────────────────────

class _OutgoingBubble extends StatelessWidget {
  const _OutgoingBubble({
    required this.message,
    required this.isDark,
    this.onRetry,
    this.onAction,
  });
  final LocalMessage message;
  final bool isDark;
  final VoidCallback? onRetry;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final failed = message.transportState == MessageTransportState.failed;
    final pending = message.transportState == MessageTransportState.pending;
    final sent = message.transportState == MessageTransportState.sent;
    final acked = message.transportState == MessageTransportState.acknowledged;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6, top: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (failed)
            GestureDetector(
              onTap: onRetry,
              child: Container(
                margin: const EdgeInsets.only(right: 6, bottom: 2),
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.refresh_rounded,
                    size: 16, color: Color(0xFFEF4444)),
              ),
            ),
          Flexible(
            child: GestureDetector(
              onLongPress: onAction,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 280),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: failed
                      ? [
                          const Color(0xFFEF4444).withValues(alpha: 0.22),
                          const Color(0xFFEF4444).withValues(alpha: 0.14),
                        ]
                      : (isDark
                          ? [
                              const Color(0xFF4F46E5),
                              const Color(0xFF818CF8),
                            ]
                          : [
                              AppColors.sky,
                              const Color(0xFF6366F1),
                            ]),
                ),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(4),
                ),
                boxShadow: [
                  BoxShadow(
                    color: (failed ? const Color(0xFFEF4444) : AppColors.sky)
                        .withValues(alpha: 0.22),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (message.isDeleted) ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.block_rounded, size: 14, color: Colors.white70),
                        const SizedBox(width: 6),
                        Text(
                          'This message was deleted',
                          style: GoogleFonts.outfit(
                            fontSize: 13.5,
                            fontStyle: FontStyle.italic,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    if (message.replyTo != null) ...[
                      _QuotedMessageWidget(
                        replyTo: message.replyTo!,
                        isOutgoing: true,
                        isDark: isDark,
                      ),
                      const SizedBox(height: 4),
                    ],
                    if (message.attachment != null) ...[
                      _EncryptedAttachmentWidget(
                        attachment: message.attachment!,
                        isOutgoing: true,
                        isDark: isDark,
                        onTap: () => context
                            .read<ChatProvider>()
                            .downloadAndDecryptAttachment(message.conversationId, message),
                      ),
                      const SizedBox(height: 6),
                    ],
                    if (message.location != null) ...[
                      _EncryptedLocationWidget(
                        location: message.location!,
                        isOutgoing: true,
                        isDark: isDark,
                      ),
                      const SizedBox(height: 6),
                    ],
                    if (message.body.isNotEmpty &&
                        message.body != '📷 Photo' &&
                        message.body != '📎 Attachment' &&
                        !(message.attachment?.isImage == true &&
                            message.body == message.attachment?.fileName) &&
                        message.location == null)
                      Text(
                        message.body,
                        style: GoogleFonts.outfit(
                          fontSize: 14.5,
                          color: Colors.white,
                          height: 1.4,
                        ),
                      ),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${_formatTime(message.createdAt)}${message.isEdited ? ' • edited' : ''}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Colors.white70,
                        ),
                      ),
                      const SizedBox(width: 4),
                      _StatusIcon(
                        pending: pending,
                        sent: sent,
                        acked: acked,
                        failed: failed,
                      ),
                    ],
                  ),
                  if (message.reactions.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _ReactionsRow(
                      message: message,
                      isOutgoing: true,
                      isDark: isDark,
                    ),
                  ],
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

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({
    required this.pending,
    required this.sent,
    required this.acked,
    required this.failed,
  });
  final bool pending, sent, acked, failed;

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return const Icon(Icons.error_outline_rounded,
          size: 13, color: Color(0xFFEF4444));
    }
    if (acked) {
      return const Icon(Icons.done_all_rounded,
          size: 13, color: Colors.white70);
    }
    if (sent) {
      return const Icon(Icons.done_rounded,
          size: 13, color: Colors.white70);
    }
    // pending
    return const SizedBox(
      width: 12,
      height: 12,
      child: CircularProgressIndicator(
        strokeWidth: 1.5,
        color: Colors.white54,
      ),
    );
  }
}

// ── Incoming Bubble ────────────────────────────────────────────────────────────

class _IncomingBubble extends StatelessWidget {
  const _IncomingBubble({
    required this.message,
    required this.isDark,
    this.onAction,
  });
  final LocalMessage message;
  final bool isDark;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, top: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Flexible(
            child: GestureDetector(
              onLongPress: onAction,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 280),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.glassCardDark
                    : AppColors.lightCard,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomRight: Radius.circular(18),
                  bottomLeft: Radius.circular(4),
                ),
                border: Border.all(
                  color: isDark
                      ? AppColors.glassBorderDark
                      : AppColors.lightBorder,
                  width: 0.9,
                ),
                boxShadow: [
                  BoxShadow(
                    color: isDark
                        ? Colors.black.withValues(alpha: 0.22)
                        : const Color(0x08000000),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (message.isGroup) ...[
                    Text(
                      message.senderUserId,
                      style: GoogleFonts.outfit(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.sky,
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  if (message.isDeleted) ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.block_rounded, size: 14, color: context.textMuted),
                        const SizedBox(width: 6),
                        Text(
                          'This message was deleted',
                          style: GoogleFonts.outfit(
                            fontSize: 13.5,
                            fontStyle: FontStyle.italic,
                            color: context.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    if (message.replyTo != null) ...[
                      _QuotedMessageWidget(
                        replyTo: message.replyTo!,
                        isOutgoing: false,
                        isDark: isDark,
                      ),
                      const SizedBox(height: 4),
                    ],
                    if (message.attachment != null) ...[
                      _EncryptedAttachmentWidget(
                        attachment: message.attachment!,
                        isOutgoing: false,
                        isDark: isDark,
                        onTap: () => context
                            .read<ChatProvider>()
                            .downloadAndDecryptAttachment(message.conversationId, message),
                      ),
                      const SizedBox(height: 6),
                    ],
                    if (message.location != null) ...[
                      _EncryptedLocationWidget(
                        location: message.location!,
                        isOutgoing: false,
                        isDark: isDark,
                      ),
                      const SizedBox(height: 6),
                    ],
                    if (message.body.isNotEmpty &&
                        message.body != '📷 Photo' &&
                        message.body != '📎 Attachment' &&
                        !(message.attachment?.isImage == true &&
                            message.body == message.attachment?.fileName) &&
                        message.location == null)
                      Text(
                        message.body,
                        style: GoogleFonts.outfit(
                          fontSize: 14.5,
                          color: context.textMain,
                          height: 1.4,
                        ),
                      ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    '${_formatTime(message.createdAt)}${message.isEdited ? ' • edited' : ''}',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: context.textMuted,
                    ),
                  ),
                  if (message.reactions.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _ReactionsRow(
                      message: message,
                      isOutgoing: false,
                      isDark: isDark,
                    ),
                  ],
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

// ── Quoted Message Widget ──────────────────────────────────────────────────

class _QuotedMessageWidget extends StatelessWidget {
  const _QuotedMessageWidget({
    required this.replyTo,
    required this.isOutgoing,
    required this.isDark,
  });

  final QuotedMessageReference replyTo;
  final bool isOutgoing;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isOutgoing
            ? Colors.black.withValues(alpha: 0.15)
            : (isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.05)),
        borderRadius: BorderRadius.circular(8),
        border: Border(
          left: BorderSide(
            color: isOutgoing ? Colors.white70 : AppColors.sky,
            width: 3,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            replyTo.senderUserId,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.outfit(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: isOutgoing ? Colors.white : AppColors.sky,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            replyTo.snippet,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.outfit(
              fontSize: 12,
              color: isOutgoing
                  ? Colors.white.withValues(alpha: 0.85)
                  : (isDark ? Colors.white70 : const Color(0xFF4B5563)),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Reactions Row ──────────────────────────────────────────────────────────

class _ReactionsRow extends StatelessWidget {
  const _ReactionsRow({
    required this.message,
    required this.isOutgoing,
    required this.isDark,
  });

  final LocalMessage message;
  final bool isOutgoing;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final currentUserId = context.read<ChatProvider>().currentUserId;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: message.reactions.entries.map((entry) {
        final emoji = entry.key;
        final count = entry.value.length;
        final hasReacted = currentUserId != null && entry.value.contains(currentUserId);
        return GestureDetector(
          onTap: () => context.read<ChatProvider>().toggleReaction(
                message: message,
                emoji: emoji,
              ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: hasReacted
                  ? (isOutgoing
                      ? Colors.white.withValues(alpha: 0.3)
                      : AppColors.sky.withValues(alpha: 0.2))
                  : (isOutgoing
                      ? Colors.black.withValues(alpha: 0.15)
                      : (isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.05))),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: hasReacted
                    ? (isOutgoing ? Colors.white : AppColors.sky)
                    : Colors.transparent,
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(emoji, style: const TextStyle(fontSize: 12)),
                if (count > 1) ...[
                  const SizedBox(width: 3),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: isOutgoing ? Colors.white : context.textMain,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}

// ── Replying Banner ────────────────────────────────────────────────────────

class _ReplyingBanner extends StatelessWidget {
  const _ReplyingBanner({
    required this.message,
    required this.isDark,
    required this.onCancel,
  });

  final LocalMessage message;
  final bool isDark;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF222238) : const Color(0xFFEEF2FF),
        border: Border(
          top: BorderSide(
            color: isDark ? AppColors.glassBorderDark : AppColors.lightBorder,
          ),
          left: const BorderSide(color: AppColors.sky, width: 4),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.reply_rounded, color: AppColors.sky, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Replying to ${message.senderUserId}',
                  style: GoogleFonts.outfit(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.sky,
                  ),
                ),
                Text(
                  message.isDeleted ? 'This message was deleted' : message.body,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.outfit(
                    fontSize: 12,
                    color: context.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: onCancel,
            color: context.textMuted,
          ),
        ],
      ),
    );
  }
}

// ── Editing Banner ─────────────────────────────────────────────────────────

class _EditingBanner extends StatelessWidget {
  const _EditingBanner({
    required this.message,
    required this.isDark,
    required this.onCancel,
  });

  final LocalMessage message;
  final bool isDark;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2B2518) : const Color(0xFFFEF3C7),
        border: Border(
          top: BorderSide(
            color: isDark ? AppColors.glassBorderDark : AppColors.lightBorder,
          ),
          left: const BorderSide(color: AppColors.gold, width: 4),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.edit_rounded, color: AppColors.gold, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Editing message',
              style: GoogleFonts.outfit(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDark ? AppColors.gold : const Color(0xFF92400E),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: onCancel,
            color: context.textMuted,
          ),
        ],
      ),
    );
  }
}

// ── Encrypted Attachment Widget ─────────────────────────────────────────────

class _EncryptedAttachmentWidget extends StatelessWidget {
  const _EncryptedAttachmentWidget({
    required this.attachment,
    required this.isOutgoing,
    required this.isDark,
    required this.onTap,
  });

  final EncryptedAttachment attachment;
  final bool isOutgoing;
  final bool isDark;
  final VoidCallback onTap;

  void _openFullScreenImage(BuildContext context, String filePath) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.close_rounded, color: Colors.white),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 4.5,
              child: Image.file(
                File(filePath),
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasLocal = attachment.localPath != null &&
        File(attachment.localPath!).existsSync();
    final isDownloading =
        attachment.downloadState == AttachmentDownloadState.downloading;
    final isUploading =
        attachment.uploadState == AttachmentUploadState.uploading;

    // Render image preview if local file exists and is an image.
    if (hasLocal && attachment.isImage) {
      return GestureDetector(
        onTap: () => _openFullScreenImage(context, attachment.localPath!),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.file(
            File(attachment.localPath!),
            width: double.infinity,
            height: 180,
            fit: BoxFit.cover,
          ),
        ),
      );
    }

    // Generic file or un-downloaded file card.
    return InkWell(
      onTap: (isDownloading || isUploading) ? null : onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isOutgoing
              ? Colors.white.withValues(alpha: 0.15)
              : (isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.04)),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isOutgoing
                ? Colors.white24
                : (isDark ? Colors.white12 : Colors.black12),
            width: 0.8,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: isOutgoing
                    ? Colors.white24
                    : AppColors.sky.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                attachment.isImage
                    ? Icons.image_rounded
                    : (attachment.isVideo
                        ? Icons.videocam_rounded
                        : (attachment.isPdf
                            ? Icons.picture_as_pdf_rounded
                            : Icons.insert_drive_file_rounded)),
                color: isOutgoing ? Colors.white : AppColors.sky,
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    attachment.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.outfit(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isOutgoing
                          ? Colors.white
                          : (isDark ? Colors.white : Colors.black87),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    attachment.formattedSize,
                    style: TextStyle(
                      fontSize: 11,
                      color: isOutgoing
                          ? Colors.white70
                          : (isDark ? Colors.white54 : Colors.black45),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isDownloading || isUploading)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white70,
                ),
              )
            else if (!hasLocal)
              Icon(
                Icons.download_rounded,
                color: isOutgoing ? Colors.white : AppColors.sky,
                size: 22,
              )
            else
              const Icon(
                Icons.check_circle_rounded,
                color: Color(0xFF10B981),
                size: 20,
              ),
          ],
        ),
      ),
    );
  }
}

// ── Encrypted Location Widget ───────────────────────────────────────────────

class _EncryptedLocationWidget extends StatelessWidget {
  const _EncryptedLocationWidget({
    required this.location,
    required this.isOutgoing,
    required this.isDark,
  });

  final EncryptedLocation location;
  final bool isOutgoing;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () async {
        final chat = context.read<ChatProvider>();
        final launched = await chat.locationService.openLocationInMaps(location);
        if (!launched && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not open map application.'),
              backgroundColor: Color(0xFFEF4444),
            ),
          );
        }
      },
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 250,
        decoration: BoxDecoration(
          color: isOutgoing
              ? Colors.white.withValues(alpha: 0.15)
              : (isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.04)),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isOutgoing
                ? Colors.white24
                : (isDark ? Colors.white12 : Colors.black12),
            width: 0.8,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Compact map preview card header
            Container(
              height: 100,
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(13)),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          const Color(0xFF1E293B),
                          const Color(0xFF0F172A),
                        ]
                      : [
                          const Color(0xFFE2E8F0),
                          const Color(0xFFCBD5E1),
                        ],
                ),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Stylized map grid lines
                  CustomPaint(
                    size: const Size(250, 100),
                    painter: _MapGridPainter(isDark: isDark),
                  ),
                  // Center Location Pin with pulsing halo
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFFEF4444).withValues(alpha: 0.2),
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.location_on_rounded,
                        color: Color(0xFFEF4444),
                        size: 26,
                      ),
                    ),
                  ),
                  // E2EE badge on map
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.location_on_rounded, size: 10, color: Colors.white70),
                          SizedBox(width: 3),
                          Text(
                            'Location',
                            style: TextStyle(fontSize: 9.5, color: Colors.white, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Location details & open in maps button
            Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          location.label?.isNotEmpty == true
                              ? location.label!
                              : 'Shared Location',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: isOutgoing
                                ? Colors.white
                                : (isDark ? Colors.white : Colors.black87),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          location.formattedCoordinates,
                          style: TextStyle(
                            fontSize: 11,
                            color: isOutgoing
                                ? Colors.white70
                                : (isDark ? Colors.white60 : Colors.black54),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: isOutgoing
                          ? Colors.white24
                          : AppColors.sky.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.open_in_new_rounded,
                      color: isOutgoing ? Colors.white : AppColors.sky,
                      size: 16,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Stylized grid painter for the compact offline map card.
class _MapGridPainter extends CustomPainter {
  const _MapGridPainter({required this.isDark});
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.08)
      ..strokeWidth = 1.0;

    // Draw grid
    for (double x = 20; x < size.width; x += 30) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
    }
    for (double y = 20; y < size.height; y += 25) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }

    // Stylized path / road
    final roadPaint = Paint()
      ..color = isDark ? Colors.white.withValues(alpha: 0.12) : Colors.black.withValues(alpha: 0.12)
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;

    final path = Path()
      ..moveTo(0, size.height * 0.7)
      ..cubicTo(
        size.width * 0.3,
        size.height * 0.8,
        size.width * 0.7,
        size.height * 0.2,
        size.width,
        size.height * 0.3,
      );
    canvas.drawPath(path, roadPaint);
  }

  @override
  bool shouldRepaint(covariant _MapGridPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

// ── Message Input Row ──────────────────────────────────────────────────────────

class _MessageInputRow extends StatelessWidget {
  const _MessageInputRow({
    required this.controller,
    required this.isDark,
    required this.isSending,
    required this.onSend,
    required this.onAttach,
  });
  final TextEditingController controller;
  final bool isDark;
  final bool isSending;
  final VoidCallback onSend;
  final VoidCallback onAttach;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              icon: Icon(
                Icons.add_photo_alternate_rounded,
                color: AppColors.sky,
                size: 26,
              ),
              onPressed: isSending ? null : onAttach,
              tooltip: 'Attach media',
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 48, maxHeight: 120),
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.glassInnerDark
                      : AppColors.lightInputFill,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: isDark
                        ? AppColors.glassBorderDark
                        : AppColors.lightBorder,
                    width: 1,
                  ),
                ),
                child: TextField(
                  controller: controller,
                  keyboardType: TextInputType.multiline,
                  maxLines: null,
                  style: GoogleFonts.outfit(
                    fontSize: 14.5,
                    color: AppColors.textMain(context),
                  ),
                  decoration: InputDecoration(
                    hintText: 'Message…',
                    hintStyle: GoogleFonts.outfit(
                      fontSize: 14.5,
                      color: AppColors.textMuted(context),
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                  textInputAction: TextInputAction.newline,
                ),
              ),
            ),
            const SizedBox(width: 8),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  colors: [AppColors.sky, AppColors.skyDeep],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.sky.withValues(alpha: 0.4),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: isSending ? null : onSend,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: isSending
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.send_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Empty Conversation State ───────────────────────────────────────────────────

class _EmptyConversation extends StatelessWidget {
  const _EmptyConversation({required this.isDark});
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
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.sky.withValues(alpha: 0.12),
                border: Border.all(
                  color: AppColors.sky.withValues(alpha: 0.35),
                  width: 1.5,
                ),
              ),
              child: Icon(
                Icons.chat_bubble_outline_rounded,
                size: 28,
                color: AppColors.sky.withValues(alpha: 0.9),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Start the conversation',
              style: GoogleFonts.outfit(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: context.textMain,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Send a message to start chatting.',
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 13.5,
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

// ── Message Load Error ─────────────────────────────────────────────────────────

class _MessageLoadError extends StatelessWidget {
  const _MessageLoadError({required this.message, required this.onRetry});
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
            Icon(Icons.warning_amber_rounded,
                size: 36, color: context.textMuted),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(fontSize: 14, color: context.textMuted),
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: onRetry,
              child: Text(
                'Retry',
                style: GoogleFonts.outfit(
                    color: AppColors.sky, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Time formatting helper ─────────────────────────────────────────────────────
String _formatTime(DateTime time) {
  final hour = time.hour.toString().padLeft(2, '0');
  final min = time.minute.toString().padLeft(2, '0');
  return '$hour:$min';
}

// ── Contact Profile Sheet (WhatsApp Style) ───────────────────────────────────

class _ContactProfileSheet extends StatelessWidget {
  const _ContactProfileSheet({
    required this.conversation,
    this.photographer,
  });

  final LocalConversation conversation;
  final PhotographerProfile? photographer;

  static void show(
    BuildContext context, {
    required LocalConversation conversation,
    PhotographerProfile? photographer,
  }) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _ContactProfileSheet(
        conversation: conversation,
        photographer: photographer,
      ),
    );
  }

  void _showFullImage(BuildContext context, String imageUrl, String title) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.network(
                imageUrl,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: GoogleFonts.outfit(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chat = context.read<ChatProvider>();
    final displayName = conversation.isGroup
        ? (conversation.groupName ?? 'Group')
        : (photographer != null && photographer!.displayName.trim().isNotEmpty
            ? photographer!.displayName
            : (conversation.remoteUsername?.isNotEmpty == true
                ? conversation.remoteUsername!
                : (chat.getDisplayName(conversation.remoteUserId) ?? conversation.remoteUserId)));

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppColors.glassSheetDark : AppColors.lightSheet,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: isDark ? AppColors.glassBorderDark : AppColors.lightBorder,
          width: 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 40,
              height: 4.5,
              margin: const EdgeInsets.only(top: 12, bottom: 12),
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 34),
              child: Column(
                children: [
                  // Avatar / Logo
                  Center(
                    child: conversation.isGroup
                        ? Container(
                            width: 92,
                            height: 92,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.sky.withValues(alpha: 0.15),
                              border: Border.all(
                                color: AppColors.sky.withValues(alpha: 0.45),
                                width: 2,
                              ),
                            ),
                            child: const Icon(
                              Icons.groups_rounded,
                              color: AppColors.sky,
                              size: 48,
                            ),
                          )
                        : (photographer != null && photographer!.logoUrl.isNotEmpty)
                            ? GestureDetector(
                                onTap: () => _showFullImage(context, photographer!.logoUrl, displayName),
                                child: Container(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: AppColors.sky.withValues(alpha: 0.45),
                                      width: 2.5,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.1),
                                        blurRadius: 16,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: ClipOval(
                                    child: Image.network(
                                      photographer!.logoUrl,
                                      width: 92,
                                      height: 92,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => ChatInitialsAvatar(userId: displayName, size: 92),
                                    ),
                                  ),
                                ),
                              )
                            : ChatInitialsAvatar(userId: displayName, size: 92),
                  ),
                  const SizedBox(height: 14),

                  // Display Name
                  Text(
                    displayName,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: context.textMain,
                    ),
                  ),

                  // Subtitle (owner name or username)
                  if (!conversation.isGroup && photographer != null && photographer!.displayOwner != photographer!.displayName) ...[
                    const SizedBox(height: 4),
                    Text(
                      'by ${photographer!.displayOwner}',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.outfit(
                        fontSize: 14,
                        color: context.textMuted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ] else if (!conversation.isGroup && photographer != null && photographer!.username.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '@${photographer!.username}',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.outfit(
                        fontSize: 13.5,
                        color: AppColors.sky,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],

                  const SizedBox(height: 18),

                  // Action Buttons (WhatsApp style)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _buildActionButton(
                        context,
                        icon: Icons.chat_bubble_rounded,
                        label: 'Message',
                        color: AppColors.sky,
                        onTap: () => Navigator.pop(context),
                      ),
                      if (photographer != null && photographer!.phone.trim().isNotEmpty) ...[
                        const SizedBox(width: 18),
                        _buildActionButton(
                          context,
                          icon: Icons.call_rounded,
                          label: 'Call',
                          color: const Color(0xFF10B981),
                          onTap: () => LauncherUtils.makePhoneCall(context, photographer!.phone),
                        ),
                        const SizedBox(width: 18),
                        _buildActionButton(
                          context,
                          icon: Icons.forum_rounded,
                          label: 'WhatsApp',
                          color: const Color(0xFF25D366),
                          onTap: () => LauncherUtils.openWhatsApp(context, photographer!.phone),
                        ),
                      ],
                    ],
                  ),

                  const SizedBox(height: 22),

                  // Profile Details
                  if (conversation.isGroup) ...[
                    _buildSectionContainer(
                      context,
                      isDark: isDark,
                      children: [
                        _buildDetailTile(
                          icon: Icons.info_outline_rounded,
                          title: 'Group Details',
                          value: 'Created ${DateFormat('d MMM yyyy').format(conversation.createdAt.toLocal())}',
                          context: context,
                        ),
                      ],
                    ),
                  ] else ...[
                    _buildSectionContainer(
                      context,
                      isDark: isDark,
                      children: [
                        if (photographer != null && photographer!.phone.trim().isNotEmpty)
                          _buildDetailTile(
                            icon: Icons.phone_rounded,
                            title: 'Phone',
                            value: photographer!.phone,
                            context: context,
                            onTap: () => LauncherUtils.makePhoneCall(context, photographer!.phone),
                          ),
                        if (photographer != null && photographer!.displayLocation.isNotEmpty) ...[
                          if (photographer!.phone.trim().isNotEmpty)
                            Divider(height: 1, color: isDark ? Colors.white12 : Colors.black12),
                          _buildDetailTile(
                            icon: Icons.location_on_rounded,
                            title: 'Location',
                            value: photographer!.displayLocation,
                            context: context,
                          ),
                        ],
                        if (photographer != null && photographer!.about.trim().isNotEmpty) ...[
                          Divider(height: 1, color: isDark ? Colors.white12 : Colors.black12),
                          _buildDetailTile(
                            icon: Icons.notes_rounded,
                            title: 'About',
                            value: photographer!.about.trim(),
                            context: context,
                          ),
                        ],
                        if (photographer != null && photographer!.email.trim().isNotEmpty) ...[
                          Divider(height: 1, color: isDark ? Colors.white12 : Colors.black12),
                          _buildDetailTile(
                            icon: Icons.email_rounded,
                            title: 'Email',
                            value: photographer!.email.trim(),
                            context: context,
                            onTap: () => LauncherUtils.sendEmail(context, photographer!.email),
                          ),
                        ],
                      ],
                    ),

                    if (photographer != null && photographer!.categories.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _buildSectionContainer(
                        context,
                        isDark: isDark,
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Categories & Services',
                                  style: GoogleFonts.outfit(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: context.textMuted,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: photographer!.categories.map((c) {
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: AppColors.sky.withValues(alpha: isDark ? 0.16 : 0.1),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: AppColors.sky.withValues(alpha: isDark ? 0.35 : 0.25),
                                        ),
                                      ),
                                      child: Text(
                                        c,
                                        style: GoogleFonts.outfit(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: AppColors.sky,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.15),
                border: Border.all(color: color.withValues(alpha: 0.35), width: 1.2),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: GoogleFonts.outfit(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: context.textMain,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionContainer(
    BuildContext context, {
    required bool isDark,
    required List<Widget> children,
  }) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: isDark ? AppColors.glassCardDark : AppColors.lightCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.glassBorderDark : AppColors.lightBorder,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _buildDetailTile({
    required IconData icon,
    required String title,
    required String value,
    required BuildContext context,
    VoidCallback? onTap,
  }) {
    final tile = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.sky),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontSize: 11.5,
                    color: context.textMuted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: GoogleFonts.outfit(
                    fontSize: 13.5,
                    color: context.textMain,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (onTap != null)
            Icon(Icons.chevron_right_rounded, size: 18, color: context.textMuted),
        ],
      ),
    );

    if (onTap != null) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: tile,
      );
    }
    return tile;
  }
}

class _ShareLocationSheet extends StatefulWidget {
  const _ShareLocationSheet({
    required this.locationService,
    required this.token,
  });

  final EncryptedLocationService locationService;
  final String token;

  @override
  State<_ShareLocationSheet> createState() => _ShareLocationSheetState();
}

class _ShareLocationSheetState extends State<_ShareLocationSheet> {
  final _searchCtrl = TextEditingController();
  final _mapsParser = GoogleMapsLocationParser();
  Timer? _debounce;

  bool _loadingCurrent = false;
  bool _searching = false;
  String? _gpsNotice;
  bool _showLocationSettingsBtn = false;
  bool _showAppSettingsBtn = false;
  List<ChatPlaceSuggestion> _results = [];

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _useCurrentLocation() async {
    if (_loadingCurrent) return;
    setState(() {
      _loadingCurrent = true;
      _gpsNotice = null;
      _showLocationSettingsBtn = false;
      _showAppSettingsBtn = false;
    });

    try {
      final loc = await widget.locationService.getCurrentLocation();
      final address = await widget.locationService.reverseGeocode(
        loc.latitude,
        loc.longitude,
        token: widget.token,
      );
      if (!mounted) return;
      Navigator.pop(
        context,
        loc.copyWith(label: address ?? 'Current Location'),
      );
    } on LocationServiceDisabledException {
      if (!mounted) return;
      setState(() {
        _gpsNotice =
            'Your GPS / Location is turned off. Please turn on Location to share your current location, or search a custom location below.';
        _showLocationSettingsBtn = true;
      });
    } on LocationPermissionPermanentlyDeniedException {
      if (!mounted) return;
      setState(() {
        _gpsNotice =
            'Location permission is disabled for Clients Hub. Open App Settings to allow location access, or search a custom location below.';
        _showAppSettingsBtn = true;
      });
    } on LocationPermissionDeniedException {
      if (!mounted) return;
      setState(() {
        _gpsNotice =
            'Location permission was denied. Allow location access or search a custom location below.';
      });
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _gpsNotice =
            'Could not get a GPS fix right now. Make sure GPS is on or search a custom location below.';
        _showLocationSettingsBtn = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _gpsNotice =
            'Unable to get your current GPS location. Please check your GPS or search a custom location below.';
        _showLocationSettingsBtn = true;
      });
    } finally {
      if (mounted) setState(() => _loadingCurrent = false);
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 2) {
      setState(() {
        _results = [];
        _searching = false;
      });
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      setState(() => _searching = true);

      try {
        // 1. Check if user pasted a Google Maps link or raw coordinates
        if (GoogleMapsLocationParser.isGoogleMapsUrlOrCoords(trimmed)) {
          final parsed = await _mapsParser.parseAsync(trimmed);
          if (parsed != null && mounted) {
            final label = parsed.placeName?.isNotEmpty == true
                ? parsed.placeName!
                : 'Google Maps Pin';
            final addr = await widget.locationService.reverseGeocode(
                  parsed.latitude,
                  parsed.longitude,
                  token: widget.token,
                ) ??
                '${parsed.latitude.toStringAsFixed(5)}, ${parsed.longitude.toStringAsFixed(5)}';
            if (!mounted) return;
            setState(() {
              _results = [
                ChatPlaceSuggestion(
                  name: label,
                  address: addr,
                  latitude: parsed.latitude,
                  longitude: parsed.longitude,
                ),
              ];
              _searching = false;
            });
            return;
          }
        }

        // 2. Search Google Maps Places API via backend
        final places = await widget.locationService.searchPlaces(
          trimmed,
          token: widget.token,
        );
        if (!mounted) return;
        setState(() {
          _results = places;
          _searching = false;
        });
      } catch (_) {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, bottomInset + 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Share Location',
            style: GoogleFonts.outfit(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: context.textMain,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Send your current GPS location or search any custom place on Google Maps',
            style: GoogleFonts.outfit(
              fontSize: 12.5,
              color: context.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          Material(
            color: AppColors.sky.withValues(alpha: isDark ? 0.16 : 0.1),
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: _loadingCurrent ? null : _useCurrentLocation,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: AppColors.sky,
                      child: _loadingCurrent
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(
                              Icons.my_location_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _loadingCurrent
                                ? 'Getting your location...'
                                : 'Send your current location',
                            style: GoogleFonts.outfit(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: context.textMain,
                            ),
                          ),
                          Text(
                            'Uses GPS & Google Maps address',
                            style: GoogleFonts.outfit(
                              fontSize: 12,
                              color: context.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: context.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_gpsNotice != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.location_off_rounded,
                        size: 18,
                        color: Color(0xFFF59E0B),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _gpsNotice!,
                          style: GoogleFonts.outfit(
                            fontSize: 12.5,
                            color: context.textMain,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_showLocationSettingsBtn || _showAppSettingsBtn) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () {
                          if (_showLocationSettingsBtn) {
                            widget.locationService.openLocationSettings();
                          } else {
                            widget.locationService.openAppSettings();
                          }
                        },
                        icon: const Icon(Icons.settings_rounded, size: 16),
                        label: Text(
                          _showLocationSettingsBtn
                              ? 'Turn On GPS'
                              : 'Open App Settings',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _searchCtrl,
            onChanged: _onSearchChanged,
            style: GoogleFonts.outfit(color: context.textMain, fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Search custom place or paste Google Maps link...',
              hintStyle: GoogleFonts.outfit(
                color: context.textMuted,
                fontSize: 13.5,
              ),
              prefixIcon: Icon(Icons.search_rounded, color: context.textMuted),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : (_searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            _onSearchChanged('');
                          },
                        )
                      : null),
              filled: true,
              fillColor: isDark
                  ? AppColors.glassInnerDark
                  : AppColors.lightInputFill,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          if (_results.isNotEmpty) ...[
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _results.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: context.textMuted.withValues(alpha: 0.15),
                ),
                itemBuilder: (ctx, i) {
                  final place = _results[i];
                  return ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    leading: const CircleAvatar(
                      radius: 17,
                      backgroundColor: Color(0xFFF59E0B),
                      child: Icon(
                        Icons.place_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                    title: Text(
                      place.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                        color: context.textMain,
                      ),
                    ),
                    subtitle: place.address.isNotEmpty
                        ? Text(
                            place.address,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.outfit(
                              fontSize: 11.5,
                              color: context.textMuted,
                            ),
                          )
                        : null,
                    onTap: () {
                      final label = place.address.isNotEmpty &&
                              place.address != place.name
                          ? '${place.name} • ${place.address}'
                          : place.name;
                      Navigator.pop(
                        context,
                        EncryptedLocation(
                          latitude: place.latitude,
                          longitude: place.longitude,
                          timestamp: DateTime.now().toUtc(),
                          label: label,
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
