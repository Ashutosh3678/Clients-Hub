import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/device_registry.dart';
import '../models/encrypted_attachment.dart';
import '../models/encrypted_location.dart';
import '../models/group_chat.dart';
import '../models/identity_verification.dart';
import '../models/local_conversation.dart';
import '../models/local_message.dart';
import '../models/photographer_request.dart';
import '../models/public_key_bundle.dart';
import '../models/quoted_message_reference.dart';
import '../services/api_config.dart';
import '../services/api_service.dart';
import '../services/encrypted_chat_transport_service.dart';
import '../services/encrypted_media_service.dart';
import '../services/encrypted_location_service.dart';
import '../services/encrypted_notification_service.dart';
import '../services/message_reporting_service.dart';
import '../services/photographer_request_service.dart';
import '../services/photographer_service.dart';
import '../services/push_token_registration_service.dart';
import '../services/group_chat_service.dart';
import '../services/identity_verification_service.dart';
import '../services/local_message_store.dart';
import '../services/multi_device_service.dart';
import '../services/crypto_account_service.dart';
import '../services/key_sync_service.dart';
import '../services/olm_message_crypto_service.dart';
import '../services/olm_session_service.dart';
import '../services/socket_io_chat_client.dart';
import 'auth_provider.dart';

/// Phase 4G — ChatProvider
///
/// Reactive state manager for E2EE conversations and messages.
/// Follows the `ChangeNotifierProxyProvider<AuthProvider, ChatProvider>` pattern
/// used by [EventsProvider] and [InvoicesProvider].
///
/// Phase 4J addition:
/// - 1:1 outgoing messages are fanned out to ALL eligible recipient devices
///   plus the sender's other own devices via [MultiDeviceService].
/// - Incoming messages from the sender's other devices (self-copies) are
///   deduplicated by clientMessageId to avoid duplicate display.
///
/// Security invariants:
/// - Plaintext is loaded from [SecureStorage] into memory for rendering ONLY.
/// - [LocalMessageStore] is the authoritative on-disk source of truth.
/// - Outgoing retry uses exact persisted ciphertext — never re-encrypts.
/// - [EncryptedChatTransportService] never exposes plaintext to the backend.
class ChatProvider extends ChangeNotifier {
  ChatProvider({
    LocalMessageStore? store,
    EncryptedChatTransportService? transport,
    IdentityVerificationService? verificationService,
    GroupChatService? groupChatService,
    MultiDeviceService? multiDeviceService,
    EncryptedMediaService? mediaService,
    EncryptedLocationService? locationService,
    MessageReportingService? reportService,
    EncryptedNotificationService? notificationService,
    PushTokenRegistrationService? tokenService,
  }) : _store = store ?? LocalMessageStore(),
       _verificationService =
           verificationService ?? IdentityVerificationService.instance,
       _groupService =
           groupChatService ??
           GroupChatService(store: store ?? LocalMessageStore()),
       _multiDevice = multiDeviceService ?? MultiDeviceService.instance,
       _mediaService = mediaService ?? EncryptedMediaService.instance,
       _locationService = locationService ?? EncryptedLocationService.instance,
       _reportService = reportService ?? MessageReportingService.instance,
       _notificationService =
           notificationService ?? EncryptedNotificationService.instance,
       _tokenService = tokenService ?? PushTokenRegistrationService.instance {
    _transport = transport;
    _initNotifications();
  }

  final LocalMessageStore _store;
  EncryptedChatTransportService? _transport;
  final IdentityVerificationService _verificationService;
  final GroupChatService _groupService;
  final MultiDeviceService _multiDevice;
  final EncryptedMediaService _mediaService;
  final EncryptedLocationService _locationService;
  final MessageReportingService _reportService;
  final EncryptedNotificationService _notificationService;
  final PushTokenRegistrationService _tokenService;

  EncryptedLocationService get locationService => _locationService;

  MessageReportingService get reportService => _reportService;

  EncryptedNotificationService get notificationService => _notificationService;

  PushTokenRegistrationService get tokenService => _tokenService;

  Future<void> _initNotifications() async {
    try {
      await _notificationService.initialize();
    } catch (_) {}
  }

  GroupChatService get groupService => _groupService;

  String? _userId;
  String? _deviceId;
  String? _token;

  /// The authenticated user's ID, exposed for UI-level conversation routing.
  String? get currentUserId => _userId;

  // ── Display Names Cache ──────────────────────────────────────────────────
  final Map<String, String> _userDisplayNames = {};

  /// Returns the human-readable display name or studio name for [userId].
  String? getDisplayName(String userId) {
    if (_userDisplayNames.containsKey(userId)) {
      return _userDisplayNames[userId];
    }
    final match = PhotographerService.preloadedPhotographers
        .where((p) => p.id == userId || p.username == userId)
        .firstOrNull;
    if (match != null) {
      final name = match.studioName.isNotEmpty
          ? match.studioName
          : (match.ownerName.isNotEmpty ? match.ownerName : match.username);
      _userDisplayNames[userId] = name;
      return name;
    }
    return null;
  }

  /// Sets or updates the human-readable display name for [userId].
  void setUserDisplayName(String userId, String displayName) {
    final trimmed = displayName.trim();
    if (trimmed.isNotEmpty && trimmed != userId) {
      _userDisplayNames[userId] = trimmed;
      notifyListeners();
    }
  }

  /// Asynchronously resolves a human-friendly name for [userId] via memory cache
  /// or backend profile lookup.
  Future<String> resolveUserDisplayName(String userId, {String? token}) async {
    final cached = getDisplayName(userId);
    if (cached != null) return cached;

    if (token != null && token.isNotEmpty) {
      try {
        final uri = Uri.parse('${ApiConfig.baseUrl}/chat/users/$userId');
        final res = await http.get(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
        );
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final u = data['user'] as Map<String, dynamic>?;
          if (u != null) {
            final studio = u['studioName'] as String? ?? '';
            final owner = u['ownerName'] as String? ?? '';
            final uname = u['username'] as String? ?? '';
            final name = studio.isNotEmpty
                ? studio
                : (owner.isNotEmpty ? owner : uname);
            if (name.isNotEmpty) {
              setUserDisplayName(userId, name);
              return name;
            }
          }
        }
      } catch (_) {}
    }
    return userId;
  }

  /// Broadcasts a newly created photographer request into the direct chat of
  /// all matching photographers in that location.
  Future<void> broadcastRequestToPhotographers({
    required PhotographerRequest request,
    required List<MatchingPhotographer> photographers,
  }) async {
    final myId = _userId;
    final myDeviceId = _deviceId ?? (myId != null ? '${myId}_dev' : 'dev_main');
    if (myId == null) return;

    final locStr = request.location.displayName.isNotEmpty
        ? request.location.displayName
        : request.location.name;

    final messageText =
        '📋 New Requirement Posted!\n\n'
        '📌 ${request.title}\n'
        '📍 Location: $locStr\n'
        '📅 Date: ${request.eventDate}${request.eventTime.isNotEmpty ? " at ${request.eventTime}" : ""}\n'
        '💰 Budget: ${request.budget.isNotEmpty ? request.budget : "Negotiable"}\n'
        '🎒 Required: ${request.requirements.isNotEmpty ? request.requirements.join(", ") : "Standard gear"}\n\n'
        '📝 Details: ${request.description}\n\n'
        'Reply here if you are available and interested!';

    final previewSnippet =
        '📋 Requirement: ${request.title} (${request.budget.isNotEmpty ? "₹${request.budget}" : locStr})';

    for (final p in photographers) {
      if (p.id == myId || p.id.isEmpty) continue;

      final displayName = p.studioName.isNotEmpty ? p.studioName : p.username;
      setUserDisplayName(p.id, displayName);

      // The relay only accepts real server conversations; a locally invented
      // "conv_<a>_<b>" id (used before) was rejected, so nothing was delivered.
      final LocalConversation conv;
      try {
        conv = await getOrCreateDirectConversation(
          recipientUserId: p.id,
          fallbackDisplayName: displayName,
        );
      } catch (e) {
        debugPrint('[ChatProvider] Broadcast: no conversation with ${p.id}: $e');
        continue;
      }
      final conversationId = conv.conversationId;
      final clientMessageId =
          'req_${DateTime.now().millisecondsSinceEpoch}_${p.id.hashCode.toUnsigned(32).toRadixString(16)}';
      _lastMessagePreviews[conversationId] = previewSnippet;

      try {
        await sendMessage(
          conversationId: conversationId,
          plaintext: messageText,
          recipientUserId: p.id,
          recipientDeviceId: conv.remoteDeviceId,
          clientMessageId: clientMessageId,
        );
      } catch (e) {
        debugPrint('[ChatProvider] Broadcast to ${p.id} failed: $e');
        // Keep an honest record — shown as not sent, never as delivered.
        // (If the send already stored the message, it carries its own state.)
        final existing = await _store.getMessageByClientMessageId(
          userId: myId,
          clientMessageId: clientMessageId,
          loadBody: false,
        );
        if (existing == null) {
          await _store.saveDirectMessage(
            currentUserId: myId,
            currentDeviceId: myDeviceId,
            recipientUserId: p.id,
            recipientDeviceId: conv.remoteDeviceId,
            conversationId: conversationId,
            clientMessageId: clientMessageId,
            plaintext: messageText,
            transportState: MessageTransportState.failed,
            timestamp: DateTime.now().toUtc(),
          );
        }
      }

      await _reloadMessages(conversationId);
    }

    await loadConversations();
    notifyListeners();
  }

  // ── Phase 4J: Multi-Device State ────────────────────────────────────────────
  // Tracks the last fan-out result for the conversation, for UI display.
  final Map<String, FanOutResult> _lastFanOutResults = {};

  /// Returns the most recent fan-out result for a conversation, or null.
  FanOutResult? lastFanOutResult(String conversationId) =>
      _lastFanOutResults[conversationId];

  // Set of clientMessageIds already processed as incoming messages on this
  // device. Used to deduplicate self-copies sent to our own other devices
  // that arrive back via the relay.
  final Set<String> _processedIncomingIds = {};

  // ── Phase 4H: Verification State ───────────────────────────────────────────
  final Map<String, IdentityVerificationInfo> _verificationInfoCache = {};

  /// Returns the cached verification info for a conversation,
  /// or null if not yet loaded.
  IdentityVerificationInfo? verificationInfo(String conversationId) =>
      _verificationInfoCache[conversationId];

  /// Loads (or refreshes) the cryptographic verification state for a conversation.
  Future<void> loadVerificationInfo(
    String conversationId,
    LocalConversation conv,
  ) async {
    final userId = _userId;
    final deviceId = _deviceId;
    if (userId == null || deviceId == null) return;
    try {
      final info = await _verificationService.getVerificationInfo(
        currentUserId: userId,
        currentDeviceId: deviceId,
        targetUserId: conv.remoteUserId,
        targetDeviceId: conv.remoteDeviceId,
      );
      if (_userId == userId) {
        _verificationInfoCache[conversationId] = info;
        notifyListeners();
      }
    } catch (_) {}
  }

  // ── Conversation List State ─────────────────────────────────────────────────
  List<LocalConversation> _conversations = [];
  bool _conversationsLoading = false;
  String? _conversationsError;

  /// In-memory decrypted last-message previews for display.
  /// Never stored to disk — derived from recent [LocalMessage.body] in memory.
  final Map<String, String> _lastMessagePreviews = {};

  List<LocalConversation> get conversations =>
      List.unmodifiable(_conversations);
  bool get conversationsLoading => _conversationsLoading;
  String? get conversationsError => _conversationsError;

  String? lastMessagePreview(String conversationId) {
    final preview = _lastMessagePreviews[conversationId];
    if (preview != null && preview.isNotEmpty) return preview;
    final conv = _conversations
        .where((c) => c.conversationId == conversationId)
        .firstOrNull;
    return conv?.lastMessagePreview;
  }

  // ── Per-conversation Message State ─────────────────────────────────────────
  final Map<String, List<LocalMessage>> _messages = {};
  final Map<String, bool> _messagesLoading = {};
  final Map<String, String?> _messagesError = {};

  List<LocalMessage> messagesFor(String conversationId) =>
      List.unmodifiable(_messages[conversationId] ?? const []);
  bool isMessagesLoading(String conversationId) =>
      _messagesLoading[conversationId] ?? false;
  String? messagesError(String conversationId) =>
      _messagesError[conversationId];

  // ── Unread counts ───────────────────────────────────────────────────────────
  final Map<String, int> _unreadCounts = {};
  int unreadCount(String conversationId) => _unreadCounts[conversationId] ?? 0;
  int get totalUnreadCount => _unreadCounts.values.fold(0, (a, b) => a + b);

  // ── Incoming subscription ───────────────────────────────────────────────────
  StreamSubscription<ReceivedEncryptedMessage>? _incomingSub;

  // ── Auth sync (ChangeNotifierProxyProvider pattern) ────────────────────────

  /// Called by [ChangeNotifierProxyProvider] whenever [AuthProvider] changes.
  ///
  /// [deviceId] is the local device identifier used by the crypto services.
  /// Pass a stable per-user device ID (e.g., derived from device fingerprint
  /// or stored locally on first launch). Falls back to `'${userId}_d1'` to
  /// provide a stable single-device context if not set.
  void syncAuth(AuthProvider auth, {String? deviceId}) {
    if (auth.isBootstrapping) return;

    final userId = auth.user?.id;
    _token = auth.token;
    final resolvedDeviceId =
        deviceId ?? (userId != null ? '${userId}_d1' : null);

    if (userId == _userId) {
      // Same user — just update token-dependent state if needed.
      return;
    }

    // User switched or logged out — close the previous account's socket so
    // it stops receiving that account's ciphertext, then clear all state.
    _teardownRealtime();
    _userId = userId;
    _deviceId = resolvedDeviceId;
    _conversations = [];
    _messages.clear();
    _messagesLoading.clear();
    _messagesError.clear();
    _lastMessagePreviews.clear();
    _unreadCounts.clear();
    _verificationInfoCache.clear();
    _conversationsError = null;
    _secureChatError = null;

    _cancelIncomingSubscription();

    if (userId != null) {
      _conversationsLoading = true;
      notifyListeners();
      _loadConversations();
      _subscribeIncoming();
      if (_token != null) {
        _bootstrapChat(userId, _token!);
      }
    } else {
      _conversationsLoading = false;
      notifyListeners();
    }
  }

  bool _bootstrappingChat = false;

  /// Why secure chat can't work on this device (engine failed to load, keys
  /// not published…). Null when everything is set up. Shown in the chat UI.
  String? _secureChatError;
  String? get secureChatError => _secureChatError;

  // Real-time layer owned by this provider.
  SocketIoChatClient? _socketClient;
  StreamSubscription<bool>? _connectionSub;
  StreamSubscription<Map<String, dynamic>>? _sessionTerminatedSub;
  Future<void>? _syncInFlight;

  /// Closes the socket and transport for the current account.
  void _teardownRealtime() {
    _connectionSub?.cancel();
    _connectionSub = null;
    _sessionTerminatedSub?.cancel();
    _sessionTerminatedSub = null;
    _syncInFlight = null;
    // Only dispose a transport this provider created in _bootstrapChat; an
    // injected transport (tests) is owned by the caller.
    final socketClient = _socketClient;
    if (socketClient == null) return;
    _cancelIncomingSubscription();
    final transport = _transport;
    _transport = null;
    _socketClient = null;
    transport?.dispose();
    socketClient.dispose();
  }

  /// Conversation list + offline message catch-up. Coalesces overlapping
  /// calls (initial connect and a fast reconnect can fire together).
  Future<void> _syncAfterConnect() {
    return _syncInFlight ??= () async {
      try {
        await syncConversationsFromServer();
        await syncPendingMessages();
        await _retryFailedOutgoing();
      } finally {
        _syncInFlight = null;
      }
    }();
  }

  Future<void> _bootstrapChat(String userId, String token) async {
    if (_bootstrappingChat) return;
    _bootstrappingChat = true;
    try {
      // 1. Get or generate persistent unique device ID
      final deviceId = await KeySyncService.instance.getOrCreateDeviceId(
        userId,
      );
      _deviceId = deviceId;

      // 2. Initialize native Vodozemac crypto engine and load/create account
      try {
        await CryptoAccountService.instance.initialize();
        await CryptoAccountService.instance.loadOrCreateAccount(
          userId: userId,
          deviceId: deviceId,
        );
        _secureChatError = null;
      } catch (e) {
        debugPrint('[ChatProvider] Crypto initialization notice: $e');
        _secureChatError =
            "Secure chat can't start on this phone: the encryption engine "
            "failed to load. Install the latest app build.";
        notifyListeners();
      }

      // 3. Register device with backend
      try {
        await KeySyncService.instance.registerDevice(
          userId: userId,
          token: token,
          deviceId: deviceId,
          platform: defaultTargetPlatform == TargetPlatform.iOS
              ? 'ios'
              : 'android',
          deviceName: defaultTargetPlatform == TargetPlatform.iOS
              ? 'iPhone'
              : 'Android Device',
        );
      } catch (e) {
        debugPrint('[ChatProvider] Device registration notice: $e');
      }

      // 4. Ensure public prekeys are published on server
      try {
        await KeySyncService.instance.checkAndReplenishOneTimeKeys(
          userId: userId,
          deviceId: deviceId,
          token: token,
        );
      } catch (e) {
        debugPrint('[ChatProvider] Prekey check notice: $e');
        _secureChatError ??=
            "Couldn't set up secure chat keys for this phone. "
            'Check your connection and reopen the app.';
        notifyListeners();
      }

      // 5. Connect Socket.IO client and configure transport
      try {
        final socketClient = SocketIoChatClient(
          serverUrl: ApiConfig.origin,
          token: token,
          deviceId: deviceId,
        );
        await socketClient.connect();

        // The user may have signed out while we were connecting.
        if (_userId != userId) {
          socketClient.dispose();
          return;
        }

        final transport = EncryptedChatTransportService(
          socketClient: socketClient,
          cryptoService: OlmMessageCryptoService.instance,
          localStore: _store,
          localUserId: userId,
          localDeviceId: deviceId,
          readAuthToken: () => _token,
        );
        _socketClient = socketClient;
        setTransport(transport);

        // Every (re)connect pulls anything that arrived while we were offline.
        _connectionSub = socketClient.connectionStateStream.listen((connected) {
          if (connected && _userId == userId) _syncAfterConnect();
        });
        _sessionTerminatedSub = socketClient.onSessionTerminated.listen((_) {
          debugPrint('[ChatProvider] Device session revoked by server.');
        });
      } catch (e) {
        debugPrint('[ChatProvider] Transport setup notice: $e');
      }

      // 6. Sync conversations and any undelivered messages from the backend
      await _syncAfterConnect();
    } catch (e) {
      debugPrint('[ChatProvider] Bootstrap error: $e');
    } finally {
      _bootstrappingChat = false;
      _conversationsLoading = false;
      notifyListeners();
    }
  }

  /// Starts or retrieves an authoritative 1:1 conversation synchronized with the backend.
  Future<LocalConversation> getOrCreateDirectConversation({
    required String recipientUserId,
    String? fallbackDisplayName,
  }) async {
    final userId = _userId;
    final token = _token;
    if (userId == null) {
      throw StateError('Cannot start conversation: user is not authenticated.');
    }

    if (token == null || token.isEmpty) {
      throw const SecureChatUnavailableException('Sign in again to chat.');
    }

    try {
      final uri = Uri.parse('${ApiConfig.baseUrl}/chat/conversations/direct');
      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
              'x-device-id': ?_deviceId,
            },
            body: jsonEncode({'recipientUserId': recipientUserId}),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final convData = body['conversation'] as Map<String, dynamic>?;
        final convId = _readServerId(convData?['_id']) ?? _readServerId(convData?['id']) ?? '';
        if (convData != null && _isServerConversationId(convId)) {
          final participants = convData['participants'] as List<dynamic>? ?? [];
          final otherUser = participants.cast<dynamic>().where((p) {
            if (p is! Map) return false;
            final id = _readServerId(p['_id']) ?? _readServerId(p['id']);
            return id == recipientUserId;
          }).firstOrNull as Map<String, dynamic>?;

          final displayName = (otherUser?['studioName'] as String?)?.isNotEmpty == true
              ? otherUser!['studioName'] as String
              : (otherUser?['username'] as String? ?? fallbackDisplayName ?? 'Photographer');

          final ids = [userId, recipientUserId]..sort();
          await _store.reassignConversationMessages(
            userId: userId,
            fromConversationId: 'conv_${ids[0]}_${ids[1]}',
            toConversationId: convId,
          );

          final localConv = LocalConversation(
            conversationId: convId,
            currentUserId: userId,
            currentDeviceId: _deviceId ?? '${userId}_d1',
            remoteUserId: recipientUserId,
            remoteDeviceId: '${recipientUserId}_dev',
            remoteUsername: displayName,
            createdAt: DateTime.now().toUtc(),
            updatedAt: DateTime.now().toUtc(),
          );
          await _store.saveConversation(localConv);
          await _loadConversations();
          notifyListeners();
          return localConv;
        }
      }

      String serverMessage = 'Unable to start the conversation. Please try again.';
      try {
        final body = jsonDecode(response.body);
        if (body is Map && body['message'] is String && (body['message'] as String).isNotEmpty) {
          serverMessage = body['message'] as String;
        }
      } catch (_) {}
      throw SecureChatUnavailableException(serverMessage);
    } on SecureChatUnavailableException {
      rethrow;
    } catch (e) {
      debugPrint('[ChatProvider] getOrCreateDirectConversation remote error: $e');
      throw const SecureChatUnavailableException(
        "Couldn't reach the server to start this chat. Check your connection and try again.",
      );
    }
  }

  String? _readServerId(dynamic value) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
    if (value is Map) {
      final oid = value[r'$oid'];
      if (oid is String && oid.trim().isNotEmpty) return oid.trim();
    }
    return null;
  }

  bool _isServerConversationId(String id) => RegExp(r'^[a-fA-F0-9]{24}$').hasMatch(id);

  /// Synchronizes existing conversations from the server.
  Future<void> syncConversationsFromServer() async {
    final userId = _userId;
    final token = _token;
    if (userId == null || token == null) return;

    try {
      final uri = Uri.parse('${ApiConfig.baseUrl}/chat/conversations');
      final res = await http
          .get(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
              'x-device-id': ?_deviceId,
            },
          )
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final convList = data['conversations'] as List<dynamic>? ?? [];

        for (final item in convList) {
          if (item is! Map) continue;
          final convId = item['_id']?.toString() ?? '';
          if (convId.isEmpty) continue;

          final participants = item['participants'] as List<dynamic>? ?? [];
          final otherUser =
              participants.firstWhere(
                    (p) => p is Map && p['_id']?.toString() != userId,
                    orElse: () => null,
                  )
                  as Map<String, dynamic>?;

          if (otherUser == null) continue;

          final remoteUserId = otherUser['_id']?.toString() ?? '';
          final remoteUsername =
              (otherUser['studioName'] as String?)?.isNotEmpty == true
              ? otherUser['studioName'] as String
              : (otherUser['username'] as String? ?? 'User');

          final lastMessageAtStr = item['lastMessageAt'] as String?;
          final lastMessageAt = lastMessageAtStr != null
              ? DateTime.tryParse(lastMessageAtStr)
              : null;

          // Respect user's explicit Delete Chat if no newer message has arrived since.
          final existingLocal = _conversations
              .where((c) => c.conversationId == convId)
              .firstOrNull;
          if (existingLocal == null) {
            final clearedAt = await _store.getConversationClearedAt(
              userId: userId,
              conversationId: convId,
            );
            if (clearedAt != null &&
                (lastMessageAt == null || !lastMessageAt.toUtc().isAfter(clearedAt))) {
              continue;
            }
          }

          final localConv = LocalConversation(
            conversationId: convId,
            currentUserId: userId,
            currentDeviceId: _deviceId ?? '${userId}_d1',
            remoteUserId: remoteUserId,
            remoteDeviceId: '${remoteUserId}_dev',
            remoteUsername: remoteUsername,
            lastMessageAt: lastMessageAt,
            createdAt: DateTime.now().toUtc(),
            updatedAt: DateTime.now().toUtc(),
          );

          await _store.saveConversation(localConv);
        }

        await _loadConversations();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[ChatProvider] syncConversationsFromServer error: $e');
    }
  }

  /// Synchronizes missed/offline messages from the server for a specific conversation.
  Future<void> syncMessagesFromServer(String conversationId) async {
    final userId = _userId;
    final token = _token;
    final deviceId = _deviceId;
    if (userId == null || token == null || deviceId == null) return;

    try {
      final uri = Uri.parse(
        '${ApiConfig.baseUrl}/chat/conversations/$conversationId/messages',
      );
      final res = await http
          .get(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
              'x-device-id': deviceId,
            },
          )
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final messageEnvelopes = data['messages'] as List<dynamic>? ?? [];

        bool hasNew = false;
        // The API returns newest first; Olm sessions must be ratcheted from
        // the oldest message (the PreKey message) forward.
        for (final raw in messageEnvelopes.reversed) {
          if (raw is! Map) continue;
          final ingested = await _ingestServerEnvelope(
            Map<String, dynamic>.from(raw),
            userId: userId,
            deviceId: deviceId,
          );
          if (ingested) hasNew = true;
        }

        if (hasNew) {
          await _reloadMessages(conversationId);
          await _reloadConversationList();
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('[ChatProvider] syncMessagesFromServer error: $e');
    }
  }

  /// Fetches every envelope addressed to this device that was never
  /// delivered (sent while we were offline or disconnected), oldest first,
  /// decrypts and stores them, then acknowledges delivery.
  Future<void> syncPendingMessages() async {
    final userId = _userId;
    final token = _token;
    final deviceId = _deviceId;
    if (userId == null || token == null || deviceId == null) return;

    final touchedConversations = <String>{};
    String? after;
    try {
      for (var page = 0; page < 20; page++) {
        final uri = Uri.parse(
          '${ApiConfig.baseUrl}/chat/messages/pending',
        ).replace(queryParameters: {'after': ?after});
        final res = await http
            .get(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $token',
                'x-device-id': deviceId,
              },
            )
            .timeout(const Duration(seconds: 15));
        if (res.statusCode != 200 || _userId != userId) break;

        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final envelopes = data['messages'] as List<dynamic>? ?? const [];
        for (final raw in envelopes) {
          if (raw is! Map) continue;
          final map = Map<String, dynamic>.from(raw);
          after = (map['messageId'] ?? map['id'])?.toString() ?? after;
          final ingested = await _ingestServerEnvelope(
            map,
            userId: userId,
            deviceId: deviceId,
          );
          if (ingested) {
            touchedConversations.add(map['conversationId']?.toString() ?? '');
          }
        }
        if (data['hasMore'] != true || envelopes.isEmpty) break;
      }
    } catch (e) {
      debugPrint('[ChatProvider] syncPendingMessages error: $e');
    }

    touchedConversations.remove('');
    if (touchedConversations.isEmpty || _userId != userId) return;
    for (final convId in touchedConversations) {
      _unreadCounts[convId] = (_unreadCounts[convId] ?? 0) + 1;
      if (_messages.containsKey(convId)) await _reloadMessages(convId);
    }
    await _reloadConversationList();
    notifyListeners();
  }

  /// Decrypts one server envelope addressed to this device and persists it.
  /// Returns true when a new message was stored. Duplicates are skipped but
  /// still acknowledged so the server stops reporting them as pending.
  Future<bool> _ingestServerEnvelope(
    Map<String, dynamic> raw, {
    required String userId,
    required String deviceId,
  }) async {
    final serverMessageId = (raw['messageId'] ?? raw['id'])?.toString() ?? '';
    final clientMessageId = raw['clientMessageId'] as String? ?? '';
    final conversationId = raw['conversationId']?.toString() ?? '';
    final senderUserId = raw['senderUserId'] as String? ?? '';
    final senderDeviceId = raw['senderDeviceId'] as String? ?? '';
    final recipientUserId = raw['recipientUserId'] as String? ?? '';
    final recipientDeviceId = raw['recipientDeviceId'] as String? ?? '';
    if (clientMessageId.isEmpty || conversationId.isEmpty) return false;

    // Olm ciphertext can only be decrypted by the device it was encrypted for.
    if (recipientUserId != userId || recipientDeviceId != deviceId) {
      return false;
    }

    final existing = await _store.getMessageByClientMessageId(
      userId: userId,
      clientMessageId: clientMessageId,
      loadBody: false,
    );
    if (existing != null) {
      if (serverMessageId.isNotEmpty) {
        _transport?.emitDeliveryReceipt(messageId: serverMessageId);
      }
      return false;
    }

    final olmPayloadMap = raw['olmPayload'] is Map
        ? Map<String, dynamic>.from(raw['olmPayload'] as Map)
        : null;
    if (olmPayloadMap == null) return false;
    final messageType = (olmPayloadMap['messageType'] as num?)?.toInt();
    final ciphertext = olmPayloadMap['ciphertext'] as String?;
    if (messageType == null || ciphertext == null) return false;

    try {
      final expectedSession = await OlmMessageCryptoService.instance
          .getValidSession(
            currentUserId: userId,
            currentDeviceId: deviceId,
            remoteUserId: senderUserId,
            remoteDeviceId: senderDeviceId,
          );

      final envelope = OlmCiphertextEnvelope(
        version: OlmMessageCryptoService.protocolVersion,
        algorithm: OlmMessageCryptoService.olmAlgorithm,
        messageType: messageType,
        ciphertext: ciphertext,
        sessionId: expectedSession?.sessionId ?? '',
        senderUserId: senderUserId,
        senderDeviceId: senderDeviceId,
        recipientUserId: recipientUserId,
        recipientDeviceId: deviceId,
        senderCurve25519Key: raw['senderIdentityKey'] as String? ?? '',
      );

      final decrypted = await OlmMessageCryptoService.instance.decryptMessage(
        currentUserId: userId,
        currentDeviceId: deviceId,
        envelope: envelope,
        expectedSenderUserId: senderUserId,
        expectedSenderDeviceId: senderDeviceId,
      );

      final serverReceivedAt = raw['serverReceivedAt'] != null
          ? DateTime.tryParse(raw['serverReceivedAt'].toString())?.toUtc() ??
                DateTime.now().toUtc()
          : DateTime.now().toUtc();

      await _store.persistIncomingAfterDecryption(
        currentUserId: userId,
        currentDeviceId: deviceId,
        senderUserId: senderUserId,
        senderDeviceId: senderDeviceId,
        conversationId: conversationId,
        clientMessageId: clientMessageId,
        serverMessageId: serverMessageId,
        plaintext: decrypted.plaintext,
        olmMessageType: messageType,
        sessionId: decrypted.sessionId,
        serverReceivedAt: serverReceivedAt,
      );

      if (serverMessageId.isNotEmpty) {
        _transport?.emitDeliveryReceipt(messageId: serverMessageId);
      }
      return true;
    } catch (e) {
      // Left undelivered on the server so a later sync can retry.
      debugPrint(
        '[ChatProvider] Offline decrypt error for $clientMessageId: $e',
      );
      return false;
    }
  }

  /// Sets or replaces the transport service (e.g., after socket connects).
  void setTransport(EncryptedChatTransportService transport) {
    _cancelIncomingSubscription();
    _transport = transport;
    if (_userId != null) _subscribeIncoming();
  }

  void joinConversationRoom(String conversationId) {
    _transport?.joinConversationRoom(conversationId);
  }

  void leaveConversationRoom(String conversationId) {
    _transport?.leaveConversationRoom(conversationId);
  }

  /// Updates the device ID explicitly (e.g., after crypto account is loaded).
  void setDeviceId(String deviceId) {
    _deviceId = deviceId;
  }

  // ── Load Conversations ──────────────────────────────────────────────────────
  Future<void> loadConversations() async {
    final userId = _userId;
    if (userId == null) return;
    _conversationsLoading = true;
    _conversationsError = null;
    notifyListeners();
    if (_token != null) {
      await syncConversationsFromServer();
    }
    await _loadConversations();
  }

  Future<void> _loadConversations() async {
    final userId = _userId;
    if (userId == null) return;
    try {
      final convs = await _store.getConversations(userId: userId);
      if (_userId != userId) return; // User switched while loading.
      _conversations = convs;
      // Seed in-memory previews and display names.
      for (final conv in convs) {
        if (conv.remoteUsername != null && conv.remoteUsername!.isNotEmpty) {
          _userDisplayNames[conv.remoteUserId] = conv.remoteUsername!;
        }
        if (!_lastMessagePreviews.containsKey(conv.conversationId)) {
          await _seedLastMessagePreview(userId, conv.conversationId);
        }
      }
      _conversationsError = null;
      await _backfillEmptyBroadcastConversations(userId);
    } catch (_) {
      _conversationsError = 'Failed to load conversations.';
    } finally {
      if (_userId == userId) {
        _conversationsLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> _seedLastMessagePreview(
    String userId,
    String conversationId,
  ) async {
    try {
      final msgs = await _store.getConversationMessages(
        userId: userId,
        conversationId: conversationId,
        loadBodies: true,
      );
      if (msgs.isNotEmpty && _userId == userId) {
        final last = msgs.last;
        if (last.body.isNotEmpty) {
          _lastMessagePreviews[conversationId] = last.body;
        }
      } else {
        final conv = _conversations
            .where((c) => c.conversationId == conversationId)
            .firstOrNull;
        if (conv?.lastMessagePreview != null &&
            conv!.lastMessagePreview!.isNotEmpty) {
          _lastMessagePreviews[conversationId] = conv.lastMessagePreview!;
        }
      }
    } catch (_) {}
  }

  Future<void> _backfillEmptyBroadcastConversations(String userId) async {
    final token = _token;
    if (token == null || token.isEmpty) return;

    try {
      final myRequests = await PhotographerRequestService().getMyRequests(
        token: token,
      );
      if (myRequests.isEmpty) return;
      final latest = myRequests.first;

      final locStr = latest.location.displayName.isNotEmpty
          ? latest.location.displayName
          : latest.location.name;

      final messageText =
          '📋 New Requirement Posted!\n\n'
          '📌 ${latest.title}\n'
          '📍 Location: $locStr\n'
          '📅 Date: ${latest.eventDate}${latest.eventTime.isNotEmpty ? " at ${latest.eventTime}" : ""}\n'
          '💰 Budget: ${latest.budget.isNotEmpty ? latest.budget : "Negotiable"}\n'
          '🎒 Required: ${latest.requirements.isNotEmpty ? latest.requirements.join(", ") : "Standard gear"}\n\n'
          '📝 Details: ${latest.description}\n\n'
          'Reply here if you are available and interested!';

      final previewSnippet =
          '📋 Requirement: ${latest.title} (${latest.budget.isNotEmpty ? "₹${latest.budget}" : locStr})';

      for (final conv in _conversations) {
        if (conv.isGroup) continue;
        final msgs = await _store.getConversationMessages(
          userId: userId,
          conversationId: conv.conversationId,
          loadBodies: false,
        );
        if (msgs.isEmpty) {
          final clientMessageId =
              'req_bf_${conv.conversationId.hashCode.toRadixString(16)}';
          await _store.saveDirectMessage(
            currentUserId: userId,
            currentDeviceId: _deviceId ?? 'dev_main',
            recipientUserId: conv.remoteUserId,
            recipientDeviceId: conv.remoteDeviceId,
            conversationId: conv.conversationId,
            clientMessageId: clientMessageId,
            plaintext: messageText,
            timestamp: conv.createdAt,
          );
          _lastMessagePreviews[conv.conversationId] = previewSnippet;
        }
      }
    } catch (_) {}
  }

  // ── Load Messages for a Conversation ───────────────────────────────────────
  final Map<String, int> _messageLoadGeneration = {};

  Future<void> loadMessages(String conversationId) async {
    final userId = _userId;
    if (userId == null) return;
    final generation = (_messageLoadGeneration[conversationId] ?? 0) + 1;
    _messageLoadGeneration[conversationId] = generation;
    _messagesLoading[conversationId] = true;
    _messagesError[conversationId] = null;
    notifyListeners();
    try {
      final msgs = await _store.getConversationMessages(
        userId: userId,
        conversationId: conversationId,
        loadBodies: true,
      );
      if (_userId != userId || _messageLoadGeneration[conversationId] != generation) return;
      _messages[conversationId] = msgs;
      _messagesError[conversationId] = null;
      // Reset unread when user opens conversation.
      _unreadCounts[conversationId] = 0;
      // Pull anything the other photographer sent while we were away.
      syncMessagesFromServer(conversationId);
      syncPendingMessages();
    } catch (_) {
      _messagesError[conversationId] = 'Failed to load messages.';
    } finally {
      if (_userId == userId) {
        _messagesLoading[conversationId] = false;
        notifyListeners();
      }
    }
  }

  // ── Phase 4I: Group Operations ─────────────────────────────────────────────

  /// Creates a new E2EE group conversation.
  Future<GroupMembership> createGroup({
    required String name,
    required List<GroupMember> initialMembers,
    String? groupId,
  }) async {
    final userId = _userId;
    final deviceId = _deviceId;
    if (userId == null || deviceId == null) {
      throw StateError('Cannot create group: user is not authenticated.');
    }

    final resolvedGroupId =
        groupId ??
        'grp_${DateTime.now().millisecondsSinceEpoch}_${name.hashCode.toRadixString(16)}';

    final membership = await _groupService.createGroup(
      userId: userId,
      deviceId: deviceId,
      groupId: resolvedGroupId,
      name: name,
      initialMembers: initialMembers,
    );

    await _reloadConversationList();
    notifyListeners();
    return membership;
  }

  /// Sends an encrypted Megolm message to a group.
  Future<void> sendGroupMessage({
    required String groupId,
    required String plaintext,
    required String clientMessageId,
  }) async {
    final userId = _userId;
    final deviceId = _deviceId;
    if (userId == null || deviceId == null) return;

    try {
      await _groupService.sendGroupMessage(
        userId: userId,
        deviceId: deviceId,
        groupId: groupId,
        plaintext: plaintext,
        clientMessageId: clientMessageId,
      );

      await _reloadMessages(groupId);
      await _reloadConversationList();
      _lastMessagePreviews[groupId] = plaintext;
      notifyListeners();
    } catch (_) {
      await _reloadMessages(groupId);
      notifyListeners();
      rethrow;
    }
  }

  // ── Phase 4K: Encrypted Media & File Attachments ─────────────────────────────

  /// Encrypts media bytes locally, uploads ciphertext to blind storage,
  /// constructs the attachment envelope, and sends it via Olm or Megolm E2EE.
  Future<void> sendAttachment({
    required String conversationId,
    required String recipientUserId,
    required String recipientDeviceId,
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? caption,
    String? token,
  }) async {
    final userId = _userId;
    final deviceId = _deviceId;
    if (userId == null || deviceId == null) return;

    // 1. Save a local preview copy for the sender and encrypt bytes using AES-GCM-256
    final localPreviewPath = await _mediaService.saveLocalPreviewBytes(
      bytes,
      fileName,
    );
    final package = await _mediaService.encryptFileBytes(
      plaintextBytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
      localSourcePath: localPreviewPath,
    );

    // 2. Upload ciphertext bytes to blind storage
    final url = await _mediaService.uploadCiphertext(
      ciphertextBytes: package.ciphertextBytes,
      fileName: fileName,
      token: token ?? _token ?? '',
    );

    final uploadedAttachment = package.attachment.copyWith(
      url: url,
      uploadState: AttachmentUploadState.uploaded,
    );

    // 3. Encode inner structured payload (caption + attachment metadata)
    final defaultBody = uploadedAttachment.isImage ? '📷 Photo' : '📎 Attachment';
    final payloadJson = jsonEncode({
      'body': caption ?? defaultBody,
      'attachment': uploadedAttachment.toJson(),
    });

    final clientMessageId =
        'att_${DateTime.now().millisecondsSinceEpoch}_${fileName.hashCode.toRadixString(16)}';

    // 4. Send via standard E2EE pipeline (Olm 1:1 or Megolm Group)
    if (recipientDeviceId == 'group') {
      await sendGroupMessage(
        groupId: conversationId,
        plaintext: payloadJson,
        clientMessageId: clientMessageId,
      );
    } else {
      await sendMessage(
        conversationId: conversationId,
        plaintext: payloadJson,
        recipientUserId: recipientUserId,
        recipientDeviceId: recipientDeviceId,
        clientMessageId: clientMessageId,
      );
    }
  }

  /// Downloads and decrypts an attachment for [message], updating local cache.
  Future<String?> downloadAndDecryptAttachment(
    String conversationId,
    LocalMessage message, {
    String? token,
  }) async {
    final userId = _userId;
    final attachment = message.attachment;
    if (userId == null || attachment == null) return null;

    try {
      final localPath = await _mediaService.downloadAndDecrypt(
        attachment: attachment,
        token: token ?? _token ?? '',
      );

      final updatedAttachment = attachment.copyWith(
        localPath: localPath,
        downloadState: AttachmentDownloadState.downloaded,
      );

      await _store.updateMessageAttachment(
        currentUserId: userId,
        localId: message.localId,
        attachment: updatedAttachment,
      );

      await _reloadMessages(conversationId);
      notifyListeners();
      return localPath;
    } catch (_) {
      final failedAttachment = attachment.copyWith(
        downloadState: AttachmentDownloadState.failed,
      );
      await _store.updateMessageAttachment(
        currentUserId: userId,
        localId: message.localId,
        attachment: failedAttachment,
      );
      await _reloadMessages(conversationId);
      notifyListeners();
      rethrow;
    }
  }

  // ── Phase 4L: Encrypted Location Sharing ─────────────────────────────────────

  /// Encodes [location] into an encrypted message payload and sends it via
  /// Olm (1:1) or Megolm (Group) E2EE channels.
  /// Coordinates are strictly protected inside the double ratchet session.
  Future<void> sendLocation({
    required String conversationId,
    required String recipientUserId,
    required String recipientDeviceId,
    required EncryptedLocation location,
  }) async {
    final userId = _userId;
    final deviceId = _deviceId;
    if (userId == null || deviceId == null) return;

    if (!location.isValid) {
      throw ArgumentError(
        'Invalid geographic coordinates: ${location.latitude}, ${location.longitude}',
      );
    }

    // 1. Structure the inner E2EE payload
    final bodyText = location.label?.isNotEmpty == true
        ? '📍 ${location.label}'
        : '📍 Shared Location';

    final payloadJson = jsonEncode({
      'body': bodyText,
      'location': location.toJson(),
    });

    final latCode = (location.latitude.abs() * 10000).round();
    final lngCode = (location.longitude.abs() * 10000).round();
    final clientMessageId =
        'loc_${DateTime.now().millisecondsSinceEpoch}_${latCode}_$lngCode';

    // 2. Dispatch via standard Olm or Megolm E2EE transport
    if (recipientDeviceId == 'group') {
      await sendGroupMessage(
        groupId: conversationId,
        plaintext: payloadJson,
        clientMessageId: clientMessageId,
      );
    } else {
      await sendMessage(
        conversationId: conversationId,
        plaintext: payloadJson,
        recipientUserId: recipientUserId,
        recipientDeviceId: recipientDeviceId,
        clientMessageId: clientMessageId,
      );
    }
  }

  // ── Phase 4O: Advanced Messaging (Replies, Edits, Deletes, Reactions) ────────

  /// Sends an encrypted reply to [replyToMessage].
  /// Quoted reference stays strictly inside the Olm/Megolm ciphertext envelope.
  Future<void> sendReply({
    required String conversationId,
    required String recipientUserId,
    required String recipientDeviceId,
    required String plaintext,
    required LocalMessage replyToMessage,
  }) async {
    final snippet = replyToMessage.isDeleted
        ? 'This message was deleted'
        : (replyToMessage.body.length > 80
              ? '${replyToMessage.body.substring(0, 80)}…'
              : replyToMessage.body);

    final replyRef = QuotedMessageReference(
      messageId: replyToMessage.clientMessageId,
      senderUserId: replyToMessage.senderUserId,
      snippet: snippet,
      attachmentType: replyToMessage.attachment?.mimeType.split('/').first,
    );

    final payloadJson = jsonEncode({
      'body': plaintext,
      'replyTo': replyRef.toJson(),
    });

    final clientMessageId =
        'rep_${DateTime.now().millisecondsSinceEpoch}_${replyRef.messageId.hashCode.abs().toRadixString(16)}';

    if (recipientDeviceId == 'group') {
      await sendGroupMessage(
        groupId: conversationId,
        plaintext: payloadJson,
        clientMessageId: clientMessageId,
      );
    } else {
      await sendMessage(
        conversationId: conversationId,
        plaintext: payloadJson,
        recipientUserId: recipientUserId,
        recipientDeviceId: recipientDeviceId,
        clientMessageId: clientMessageId,
      );
    }
  }

  /// Edits an outgoing text message and propagates the encrypted edit to all participants.
  Future<void> editMessage({
    required LocalMessage originalMessage,
    required String newBody,
  }) async {
    final userId = _userId;
    if (userId == null) return;
    if (originalMessage.direction != MessageDirection.outgoing ||
        originalMessage.isDeleted) {
      throw StateError('Cannot edit this message.');
    }

    final editedAt = DateTime.now().toUtc();
    final editPayload = jsonEncode({
      'type': 'edit',
      'targetMessageId': originalMessage.clientMessageId,
      'newBody': newBody,
      'editedAt': editedAt.toIso8601String(),
    });

    // 1. Update local storage
    await _store.editMessageBody(
      userId: userId,
      localId: originalMessage.localId,
      newBody: newBody,
      editedAt: editedAt,
    );

    // 2. Transmit encrypted edit update to other devices/participants
    final clientMessageId =
        'edit_${DateTime.now().millisecondsSinceEpoch}_${originalMessage.clientMessageId.hashCode.abs().toRadixString(16)}';

    if (originalMessage.isGroup) {
      await sendGroupMessage(
        groupId: originalMessage.conversationId,
        plaintext: editPayload,
        clientMessageId: clientMessageId,
      );
    } else {
      await sendMessage(
        conversationId: originalMessage.conversationId,
        plaintext: editPayload,
        recipientUserId: originalMessage.recipientUserId,
        recipientDeviceId: originalMessage.recipientDeviceId,
        clientMessageId: clientMessageId,
      );
    }

    await _reloadMessages(originalMessage.conversationId);
    notifyListeners();
  }

  /// Deletes an outgoing message for everyone by propagating an encrypted tombstone.
  Future<void> deleteMessageForEveryone({required LocalMessage message}) async {
    final userId = _userId;
    if (userId == null) return;
    if (message.direction != MessageDirection.outgoing || message.isDeleted) {
      throw StateError('Cannot delete this message for everyone.');
    }

    final deletedAt = DateTime.now().toUtc();
    final deletePayload = jsonEncode({
      'type': 'delete',
      'targetMessageId': message.clientMessageId,
      'deletedAt': deletedAt.toIso8601String(),
    });

    // 1. Update local storage to tombstone state
    await _store.markMessageDeleted(
      userId: userId,
      localId: message.localId,
      deletedAt: deletedAt,
    );

    // 2. Transmit encrypted delete tombstone
    final clientMessageId =
        'del_${DateTime.now().millisecondsSinceEpoch}_${message.clientMessageId.hashCode.abs().toRadixString(16)}';

    if (message.isGroup) {
      await sendGroupMessage(
        groupId: message.conversationId,
        plaintext: deletePayload,
        clientMessageId: clientMessageId,
      );
    } else {
      await sendMessage(
        conversationId: message.conversationId,
        plaintext: deletePayload,
        recipientUserId: message.recipientUserId,
        recipientDeviceId: message.recipientDeviceId,
        clientMessageId: clientMessageId,
      );
    }

    await _reloadMessages(message.conversationId);
    notifyListeners();
  }

  /// Deletes a message locally for the current user only (no network transmission).
  Future<void> deleteMessageForMe({required LocalMessage message}) async {
    final userId = _userId;
    if (userId == null) return;

    await _store.deleteMessageForMe(
      userId: userId,
      localId: message.localId,
      conversationId: message.conversationId,
    );

    await _reloadMessages(message.conversationId);
    notifyListeners();
  }

  /// Toggles an emoji reaction on [message] and propagates the update via E2EE.
  Future<void> toggleReaction({
    required LocalMessage message,
    required String emoji,
  }) async {
    final userId = _userId;
    if (userId == null || message.isDeleted) return;

    final hasReacted = message.reactions[emoji]?.contains(userId) ?? false;
    final action = hasReacted ? 'remove' : 'add';

    final updatedReactions = Map<String, List<String>>.from(
      message.reactions.map((k, v) => MapEntry(k, List<String>.from(v))),
    );
    final userList = updatedReactions[emoji] ?? <String>[];
    if (action == 'remove') {
      userList.remove(userId);
      if (userList.isEmpty) {
        updatedReactions.remove(emoji);
      } else {
        updatedReactions[emoji] = userList;
      }
    } else {
      if (!userList.contains(userId)) {
        userList.add(userId);
      }
      updatedReactions[emoji] = userList;
    }

    // 1. Update local storage
    await _store.updateMessageReactions(
      userId: userId,
      localId: message.localId,
      reactions: updatedReactions,
    );

    // 2. Transmit encrypted reaction update
    final reactionPayload = jsonEncode({
      'type': 'reaction',
      'targetMessageId': message.clientMessageId,
      'emoji': emoji,
      'action': action,
    });

    final clientMessageId =
        'react_${DateTime.now().millisecondsSinceEpoch}_${message.clientMessageId.hashCode.abs().toRadixString(16)}';

    if (message.isGroup) {
      await sendGroupMessage(
        groupId: message.conversationId,
        plaintext: reactionPayload,
        clientMessageId: clientMessageId,
      );
    } else {
      await sendMessage(
        conversationId: message.conversationId,
        plaintext: reactionPayload,
        recipientUserId: message.recipientUserId,
        recipientDeviceId: message.recipientDeviceId,
        clientMessageId: clientMessageId,
      );
    }

    await _reloadMessages(message.conversationId);
    notifyListeners();
  }

  final Map<String, String> _userPrimaryDevice = {};

  Future<String> _ensureOlmSession({
    required String currentUserId,
    required String currentDeviceId,
    required String recipientUserId,
    required String candidateDeviceId,
    String? conversationId,
  }) async {
    var targetDeviceId = candidateDeviceId;
    if ((targetDeviceId.endsWith('_dev') || targetDeviceId.contains('_dev')) &&
        _userPrimaryDevice.containsKey(recipientUserId)) {
      targetDeviceId = _userPrimaryDevice[recipientUserId]!;
    }

    final hasSession = await OlmSessionService.instance.hasSession(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: recipientUserId,
      remoteDeviceId: targetDeviceId,
    );

    if (!hasSession && _token != null) {
      try {
        final bundle = await KeySyncService.instance.claimKeyBundle(
          currentUserId: currentUserId,
          currentDeviceId: currentDeviceId,
          targetUserId: recipientUserId,
          token: _token!,
        );
        targetDeviceId = bundle.deviceId;
        _userPrimaryDevice[recipientUserId] = targetDeviceId;

        await OlmSessionService.instance.createOutboundSession(
          currentUserId: currentUserId,
          currentDeviceId: currentDeviceId,
          recipientUserId: recipientUserId,
          recipientDeviceId: bundle.deviceId,
          keyBundle: bundle,
        );
      } catch (e) {
        debugPrint('[ChatProvider] Ensure session claim error: $e');
        // Definite answers mean no session can be made, so stop here and say
        // why. Other errors (e.g. a network blip) fall through; the send then
        // fails with its own error, which the chat screen also shows.
        final definite = e is CryptoAccountNotReadyException ||
            e is CryptoEngineException ||
            (e is ApiException && (e.statusCode == 404 || e.statusCode == 409));
        if (definite) {
          throw SecureChatUnavailableException(_describeClaimError(e));
        }
      }
    } else {
      _userPrimaryDevice[recipientUserId] = targetDeviceId;
    }

    if (conversationId != null && targetDeviceId != candidateDeviceId) {
      final conv = _conversations
          .where((c) => c.conversationId == conversationId)
          .firstOrNull;
      if (conv != null && conv.remoteDeviceId != targetDeviceId) {
        final updatedConv = conv.copyWith(remoteDeviceId: targetDeviceId);
        await _store.saveConversation(updatedConv);
      }
    }

    final ready = await OlmSessionService.instance.hasSession(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: recipientUserId,
      remoteDeviceId: targetDeviceId,
    );
    if (!ready || _isPlaceholderDeviceId(targetDeviceId)) {
      throw SecureChatUnavailableException(
        _secureChatError ??
            "Couldn't open a secure chat with this photographer. Ask them to open the app, then try again.",
      );
    }

    return targetDeviceId;
  }

  /// Conversation records are created with a stand-in device id (`<user>_dev`)
  /// until the recipient's real device is claimed. Sending to that stand-in is
  /// rejected by the server, so the other person never sees the message.
  bool _isPlaceholderDeviceId(String deviceId) =>
      deviceId.endsWith('_dev') || deviceId.endsWith('_d1') || deviceId == 'dev_main';

  /// Plain-language reason a recipient's keys could not be fetched.
  String _describeClaimError(Object e) =>
      describeKeyClaimError(e, setupError: _secureChatError);

  /// Maps a key-claim failure to a message for the user. [setupError] is
  /// this phone's own secure-chat problem, when known.
  @visibleForTesting
  static String describeKeyClaimError(Object e, {String? setupError}) {
    if (e is CryptoAccountNotReadyException || e is CryptoEngineException) {
      return setupError ??
          "Secure chat isn't set up on this phone yet. Reopen the app and try again.";
    }
    if (e is ApiException) {
      if (e.statusCode == 404) {
        return "This photographer hasn't set up secure chat yet. Ask them to "
            'open the latest version of the app, then try again.';
      }
      if (e.statusCode == 409) {
        return "This photographer's secure-chat keys need refreshing. Ask them "
            'to open the app, then try again.';
      }
      if (e.statusCode == 0) {
        return "Couldn't reach the server. Check your connection and try again.";
      }
      return e.message;
    }
    return "Couldn't start a secure chat session. Please try again.";
  }

  // ── Send Message ────────────────────────────────────────────────────────────

  /// Sends an encrypted message (either 1:1 Olm or Megolm Group).
  ///
  /// Flow:
  /// 1. Encrypt and persist outgoing message BEFORE transport.
  /// 2. Emit via [EncryptedChatTransportService] or [GroupChatService].
  /// 3. Update local message state on ack or failure.
  ///
  /// Phase 4J: For 1:1 messages, fans out to ALL eligible recipient devices
  /// plus the sender's other own devices via [MultiDeviceService].
  /// A per-device clientMessageId suffix keeps records unique.
  Future<void> sendMessage({
    required String conversationId,
    required String plaintext,
    required String recipientUserId,
    required String recipientDeviceId,
    required String clientMessageId,
  }) async {
    // If destination is a group, route to group sender
    if (recipientDeviceId == 'group') {
      return sendGroupMessage(
        groupId: conversationId,
        plaintext: plaintext,
        clientMessageId: clientMessageId,
      );
    }

    final userId = _userId;
    final deviceId = _deviceId;
    final transport = _transport;
    if (userId == null || deviceId == null) {
      throw const SecureChatUnavailableException('You are signed out. Sign in again to chat.');
    }
    if (transport == null) {
      throw SecureChatUnavailableException(
        _secureChatError ?? 'Chat is still connecting. Try again in a moment.',
      );
    }

    try {
      // Phase 4J: build complete device fan-out list
      final fanOutDevices = await _multiDevice.buildFanOutList(
        senderUserId: userId,
        senderDeviceId: deviceId,
        recipientUserId: recipientUserId,
      );

      if (fanOutDevices.isEmpty) {
        // No devices in registry — fall back to single primary device
        final resolvedDeviceId = await _ensureOlmSession(
          currentUserId: userId,
          currentDeviceId: deviceId,
          recipientUserId: recipientUserId,
          candidateDeviceId: recipientDeviceId,
          conversationId: conversationId,
        );

        await transport.sendEncryptedMessage(
          currentUserId: userId,
          currentDeviceId: deviceId,
          recipientUserId: recipientUserId,
          recipientDeviceId: resolvedDeviceId,
          conversationId: conversationId,
          clientMessageId: clientMessageId,
          plaintext: plaintext,
        );
        _processedIncomingIds.add(clientMessageId);
      } else {
        // Fan-out to all eligible devices
        for (final device in fanOutDevices) {
          await _ensureOlmSession(
            currentUserId: userId,
            currentDeviceId: deviceId,
            recipientUserId: device.userId,
            candidateDeviceId: device.deviceId,
            conversationId: device.userId == recipientUserId ? conversationId : null,
          );
        }

        final fanOutResult = await transport.sendToAllDevices(
          currentUserId: userId,
          currentDeviceId: deviceId,
          conversationId: conversationId,
          baseClientMessageId: clientMessageId,
          plaintext: plaintext,
          targetDevices: fanOutDevices,
        );
        _lastFanOutResults[conversationId] = fanOutResult;
        _processedIncomingIds.add(clientMessageId);
        if (!fanOutResult.anySucceeded) {
          final reason = fanOutResult.results
              .map((result) => result.errorMessage)
              .whereType<String>()
              .where((message) => message.isNotEmpty)
              .firstOrNull;
          throw StateError(reason ?? 'Message was not delivered.');
        }
      }

      await _reloadMessages(conversationId);
      await _reloadConversationList();
      final trimmed = plaintext.trim();
      final isControl = trimmed.startsWith('{"type":"delete"') ||
          trimmed.startsWith('{"type":"edit"') ||
          trimmed.startsWith('{"type":"reaction"');
      if (!isControl) {
        _lastMessagePreviews[conversationId] = plaintext;
      }
      notifyListeners();
    } catch (e) {
      await _keepUndeliveredCopy(
        conversationId: conversationId,
        plaintext: plaintext,
        recipientUserId: recipientUserId,
        recipientDeviceId: recipientDeviceId,
        clientMessageId: clientMessageId,
      );
      await _reloadMessages(conversationId);
      notifyListeners();
      final reason = e is SecureChatUnavailableException ? e.message : _friendlySendError(e);
      throw MessageNotDeliveredException(reason);
    }
  }

  /// Leaves the typed text in the thread when encryption or delivery fails,
  /// instead of clearing the composer and showing an empty chat.
  Future<void> _keepUndeliveredCopy({
    required String conversationId,
    required String plaintext,
    required String recipientUserId,
    required String recipientDeviceId,
    required String clientMessageId,
  }) async {
    final userId = _userId;
    final deviceId = _deviceId;
    if (userId == null || deviceId == null || plaintext.trim().isEmpty) return;
    final existing = await _store.getConversationMessages(
      userId: userId,
      conversationId: conversationId,
      loadBodies: false,
    );
    final alreadyStored = existing.any(
      (message) =>
          message.clientMessageId == clientMessageId ||
          message.clientMessageId.startsWith('${clientMessageId}_'),
    );
    if (alreadyStored) return;
    await _store.saveDirectMessage(
      currentUserId: userId,
      currentDeviceId: deviceId,
      recipientUserId: recipientUserId,
      recipientDeviceId: recipientDeviceId,
      conversationId: conversationId,
      clientMessageId: clientMessageId,
      plaintext: plaintext,
      transportState: MessageTransportState.failed,
    );
  }

  String _friendlySendError(Object error) {
    if (error is SecureChatUnavailableException) return error.message;
    if (error is TransportNotConnectedException) {
      return "Couldn't reach the chat server. This message stays in the chat and will send when the connection is back.";
    }
    if (error is TransportServerException) return error.message;
    if (error is TransportException) return error.message;
    final text = error.toString();
    if (text.startsWith('StateError: ')) return text.substring('StateError: '.length);
    return 'Message not sent. Please try again.';
  }

  Future<void> _retryFailedOutgoing() async {
    final userId = _userId;
    final deviceId = _deviceId;
    final transport = _transport;
    if (userId == null || deviceId == null || transport == null) return;
    final convs = await _store.getConversations(userId: userId);
    for (final conv in convs) {
      if (conv.isGroup) continue;
      final msgs = await _store.getConversationMessages(
        userId: userId,
        conversationId: conv.conversationId,
        loadBodies: false,
      );
      for (final msg in msgs) {
        if (msg.direction != MessageDirection.outgoing) continue;
        if (msg.transportState != MessageTransportState.failed &&
            msg.transportState != MessageTransportState.pending) {
          continue;
        }
        if (_isPlaceholderDeviceId(msg.recipientDeviceId)) continue;
        try {
          await transport.retryFailedMessage(
            currentUserId: userId,
            currentDeviceId: deviceId,
            localId: msg.localId,
          );
        } catch (_) {}
      }
      if (_messages.containsKey(conv.conversationId)) {
        await _reloadMessages(conv.conversationId);
      }
    }
  }

  // ── Retry Failed Message ────────────────────────────────────────────────────

  /// Retries a failed outgoing message using its exact persisted ciphertext.
  /// Never re-encrypts. Silently ignores if envelope is missing.
  Future<void> retryMessage(String localId) async {
    final userId = _userId;
    final deviceId = _deviceId;
    final transport = _transport;
    if (userId == null || deviceId == null || transport == null) return;

    final msg = await _store.getMessageByLocalId(
      userId: userId,
      localId: localId,
      loadBody: false,
    );
    if (msg == null ||
        msg.direction != MessageDirection.outgoing ||
        msg.transportState != MessageTransportState.failed) {
      return;
    }

    try {
      await transport.retryFailedMessage(
        currentUserId: userId,
        currentDeviceId: deviceId,
        localId: localId,
      );
    } catch (_) {
      // Ignore — store will reflect failed state.
    }

    await _reloadMessages(msg.conversationId);
    notifyListeners();
  }

  // ── Incoming Message Handler ────────────────────────────────────────────────
  void _subscribeIncoming() {
    final transport = _transport;
    if (transport == null) return;
    _incomingSub = transport.incomingMessages.listen(_handleIncomingMessage);
  }

  Future<void> _handleIncomingMessage(ReceivedEncryptedMessage msg) async {
    final userId = _userId;
    if (userId == null) return;
    if (msg.recipientUserId != userId) return; // Not for this user.

    // Phase 4J: Deduplicate self-copies of messages we sent to our own other
    // devices. When we receive our own message bounced back via relay, the
    // transport has already decrypted it and stored it, so we only need to
    // suppress the UI notification to avoid double display.
    if (msg.senderUserId == userId) {
      // Self-copy: reload messages silently if stored, don't add unread count.
      final convId = msg.conversationId;
      await _reloadMessages(convId);
      await _reloadConversationList();
      notifyListeners();
      return;
    }

    final convId = msg.conversationId;
    _userPrimaryDevice[msg.senderUserId] = msg.senderDeviceId;

    final convIndex = _conversations.indexWhere(
      (c) => c.conversationId == convId,
    );
    if (convIndex == -1) {
      var senderName = getDisplayName(msg.senderUserId);
      if (senderName == null || senderName.isEmpty) {
        final resolved = await resolveUserDisplayName(
          msg.senderUserId,
          token: _token,
        );
        if (resolved != msg.senderUserId && resolved.isNotEmpty) {
          senderName = resolved;
        }
      }
      final newConv = LocalConversation(
        conversationId: convId,
        currentUserId: userId,
        currentDeviceId: _deviceId ?? '${userId}_d1',
        remoteUserId: msg.senderUserId,
        remoteDeviceId: msg.senderDeviceId,
        remoteUsername: senderName ?? 'Photographer',
        lastMessageAt: DateTime.now().toUtc(),
        lastMessagePreview: msg.plaintext,
        createdAt: DateTime.now().toUtc(),
        updatedAt: DateTime.now().toUtc(),
      );
      await _store.saveConversation(newConv);
    } else {
      final existing = _conversations[convIndex];
      if (existing.remoteDeviceId != msg.senderDeviceId) {
        final updated = existing.copyWith(
          remoteDeviceId: msg.senderDeviceId,
          lastMessageAt: DateTime.now().toUtc(),
          lastMessagePreview: msg.plaintext,
        );
        await _store.saveConversation(updated);
      }
    }
    await _reloadMessages(convId);
    await _reloadConversationList();

    // Update in-memory preview with decrypted plaintext.
    _lastMessagePreviews[convId] = msg.plaintext;

    // Phase 4O: Check if incoming message is an edit, delete, or reaction update.
    // If so, suppress unread badge increment and notification alert.
    bool isControlMessage = false;
    try {
      final trimmed = msg.plaintext.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        final parsed = jsonDecode(trimmed) as Map<String, dynamic>;
        final type = parsed['type'] as String?;
        if (type == 'edit' || type == 'delete' || type == 'reaction') {
          isControlMessage = true;
        }
      }
    } catch (_) {}

    if (isControlMessage) {
      notifyListeners();
      return;
    }

    // Increment unread count.
    _unreadCounts[convId] = (_unreadCounts[convId] ?? 0) + 1;

    // Phase 4N: Fire privacy-preserving local notification without plaintext.
    _showPrivacyPreservingNotification(msg);

    // Auto-download incoming image attachments from Cloudinary/storage so the
    // recipient sees the photo immediately without needing to tap first.
    final latestMsg = (_messages[convId] ?? const [])
        .where((m) => m.clientMessageId == msg.clientMessageId)
        .firstOrNull;
    if (latestMsg?.attachment != null &&
        latestMsg!.attachment!.isImage &&
        (latestMsg.attachment!.localPath == null ||
            latestMsg.attachment!.localPath!.isEmpty)) {
      unawaited(
        downloadAndDecryptAttachment(convId, latestMsg).catchError((_) => null),
      );
    }

    notifyListeners();
  }

  Future<void> _showPrivacyPreservingNotification(
    ReceivedEncryptedMessage msg,
  ) async {
    try {
      // Look up isGroup from the in-memory conversation list to avoid carrying
      // it on ReceivedEncryptedMessage (which has no such field).
      final conv = _conversations
          .where((c) => c.conversationId == msg.conversationId)
          .firstOrNull;
      final isGroup = conv?.isGroup ?? false;

      String? senderName;
      if (!isGroup) {
        final convName = conv?.remoteUsername?.trim() ?? '';
        final rawIdPattern = RegExp(r'^[a-fA-F0-9]{24}$');
        if (convName.isNotEmpty &&
            convName != 'Photographer' &&
            convName != 'User' &&
            !rawIdPattern.hasMatch(convName)) {
          senderName = convName;
        } else {
          senderName = getDisplayName(msg.senderUserId);
          if (senderName == null || senderName.isEmpty) {
            final resolved = await resolveUserDisplayName(
              msg.senderUserId,
              token: _token,
            );
            if (resolved != msg.senderUserId && resolved.isNotEmpty) {
              senderName = resolved;
            }
          }
        }
      }

      await _notificationService.showMessageNotification(
        payload: EncryptedNotificationPayload(
          conversationId: msg.conversationId,
          senderUserId: msg.senderUserId,
          senderDisplayName: senderName,
          groupName: conv?.groupName,
          isGroup: isGroup,
          clientMessageId: msg.clientMessageId,
        ),
      );
    } catch (_) {}
  }

  // ── Helpers ─────────────────────────────────────────────────────────────────
  Future<void> _reloadMessages(String conversationId) async {
    final userId = _userId;
    if (userId == null) return;
    final generation = (_messageLoadGeneration[conversationId] ?? 0) + 1;
    _messageLoadGeneration[conversationId] = generation;
    try {
      final msgs = await _store.getConversationMessages(
        userId: userId,
        conversationId: conversationId,
        loadBodies: true,
      );
      if (_userId != userId || _messageLoadGeneration[conversationId] != generation) return;
      _messages[conversationId] = msgs;
    } catch (_) {}
  }

  Future<void> _reloadConversationList() async {
    final userId = _userId;
    if (userId == null) return;
    try {
      final convs = await _store.getConversations(userId: userId);
      if (_userId != userId) return;
      _conversations = convs;
    } catch (_) {}
  }

  /// Clears unread counter when user enters a conversation.
  void markConversationRead(String conversationId) {
    if ((_unreadCounts[conversationId] ?? 0) > 0) {
      _unreadCounts[conversationId] = 0;
      _notificationService.cancelForConversation(conversationId);
      notifyListeners();
    }
  }

  /// Clears all messages in [conversationId] on this device (WhatsApp-style).
  /// Keeps the conversation entry so future messages still arrive cleanly.
  Future<void> clearChat(String conversationId) async {
    final userId = _userId;
    if (userId == null) return;
    await _store.clearConversationMessages(
      userId: userId,
      conversationId: conversationId,
    );
    _messages[conversationId] = [];
    _lastMessagePreviews.remove(conversationId);
    _unreadCounts[conversationId] = 0;
    _notificationService.cancelForConversation(conversationId);
    await _reloadConversationList();
    notifyListeners();
  }

  /// Deletes [conversationId] and its local message history from this device.
  Future<void> deleteConversation(String conversationId) async {
    final userId = _userId;
    if (userId == null) return;
    await _store.deleteConversation(
      userId: userId,
      conversationId: conversationId,
    );
    _messages.remove(conversationId);
    _lastMessagePreviews.remove(conversationId);
    _unreadCounts.remove(conversationId);
    _notificationService.cancelForConversation(conversationId);
    await _reloadConversationList();
    notifyListeners();
  }

  /// Clears all state on explicit logout.
  void clearForLogout({String? authToken}) {
    final oldUserId = _userId;
    final oldDeviceId = _deviceId;
    if (oldUserId != null && oldDeviceId != null) {
      _tokenService.unregisterToken(
        userId: oldUserId,
        deviceId: oldDeviceId,
        authToken: authToken,
      );
    }
    _teardownRealtime();
    _cancelIncomingSubscription();
    _userId = null;
    _deviceId = null;
    _conversations = [];
    _messages.clear();
    _messagesLoading.clear();
    _messagesError.clear();
    _lastMessagePreviews.clear();
    _unreadCounts.clear();
    _verificationInfoCache.clear();
    _lastFanOutResults.clear();
    _processedIncomingIds.clear();
    _messageLoadGeneration.clear();
    _conversationsLoading = false;
    _conversationsError = null;
    notifyListeners();
  }

  void _cancelIncomingSubscription() {
    _incomingSub?.cancel();
    _incomingSub = null;
  }

  @override
  void dispose() {
    _teardownRealtime();
    _cancelIncomingSubscription();
    super.dispose();
  }

  /// Current device ID used for E2EE cryptography.
  String? get currentDeviceId => _deviceId;

  // ── Phase 4J: Multi-Device Public API ───────────────────────────────────────

  /// Returns all eligible (non-revoked) known devices for a remote user.
  /// Used for UI display (device list in conversation detail).
  Future<List<KnownDevice>> getEligibleDevicesFor(String targetUserId) async {
    final userId = _userId;
    if (userId == null) return [];
    return _multiDevice.getEligibleDevices(
      ownerUserId: userId,
      targetUserId: targetUserId,
    );
  }

  /// Returns all known devices for a remote user including revoked tombstones.
  Future<List<KnownDevice>> getAllKnownDevicesFor(String targetUserId) async {
    final userId = _userId;
    if (userId == null) return [];
    return _multiDevice.getAllKnownDevices(
      ownerUserId: userId,
      targetUserId: targetUserId,
    );
  }

  /// Registers a new device observation for a remote user.
  /// Identity key mismatches throw [IdentityKeyChangedException].
  Future<KnownDevice> observeRemoteDevice(DeviceIdentity identity) async {
    final userId = _userId;
    if (userId == null) throw StateError('Not authenticated.');
    return _multiDevice.observeDevice(ownerUserId: userId, identity: identity);
  }

  /// Tombstones a remote device as revoked.
  /// Future messages to that device will be blocked.
  Future<void> revokeRemoteDevice({
    required String targetUserId,
    required String targetDeviceId,
  }) async {
    final userId = _userId;
    if (userId == null) return;
    await _multiDevice.revokeDevice(
      ownerUserId: userId,
      targetUserId: targetUserId,
      targetDeviceId: targetDeviceId,
    );
    notifyListeners();
  }

  /// Returns all eligible own devices (sender's other devices) excluding current.
  Future<List<KnownDevice>> getOwnOtherDevices() async {
    final userId = _userId;
    final deviceId = _deviceId;
    if (userId == null || deviceId == null) return [];
    return _multiDevice.getOwnEligibleDevices(
      userId: userId,
      currentDeviceId: deviceId,
    );
  }

  // ── Visible for testing ─────────────────────────────────────────────────────
  @visibleForTesting
  String? get userId => _userId;

  @visibleForTesting
  String? get deviceId => _deviceId;
}

/// A message could not be sent because secure chat isn't usable right now.
/// [message] is written for the user.
class SecureChatUnavailableException implements Exception {
  const SecureChatUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The text is already in the thread, but it did not reach the other person.
class MessageNotDeliveredException implements Exception {
  const MessageNotDeliveredException(this.message);

  final String message;

  @override
  String toString() => message;
}