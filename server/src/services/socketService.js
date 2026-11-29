const { Server } = require('socket.io');
const mongoose = require('mongoose');
const { socketAuthMiddleware } = require('../middleware/socketAuth');
const Conversation = require('../models/Conversation');
const MessageEnvelope = require('../models/MessageEnvelope');
const UserDevice = require('../models/UserDevice');
const DeviceKeyBundle = require('../models/DeviceKeyBundle');
const logger = require('../config/logger');

let io = null;

function initSocket(httpServer, options = {}) {
  if (io) return io;

  io = new Server(httpServer, {
    cors: options.cors || {
      origin: '*',
      methods: ['GET', 'POST'],
    },
    pingTimeout: 30000,
    pingInterval: 25000,
    ...options,
  });

  // Apply authentication and active-device validation middleware
  io.use(socketAuthMiddleware);

  io.on('connection', (socket) => {
    const { userId, deviceId } = socket;

    // Join isolated rooms
    socket.join(`device:${deviceId}`);
    socket.join(`user:${userId}`);

    socket.on('conv:join', async (data, callback) => {
      const convId = typeof data === 'string' ? data : data?.conversationId;
      const reply = (payload) => {
        if (typeof callback === 'function') callback(payload);
      };
      if (!convId || !mongoose.Types.ObjectId.isValid(convId)) {
        return reply({ success: false, code: 'INVALID_CONVERSATION_ID' });
      }
      try {
        // Only participants may join a conversation room.
        const isMember = await Conversation.exists({ _id: convId, participants: userId });
        if (!isMember) {
          logger.warn('Rejected conv:join for non-participant', { userId, deviceId, convId });
          return reply({ success: false, code: 'CONVERSATION_ACCESS_DENIED' });
        }
        socket.join(`conv:${convId}`);
        return reply({ success: true });
      } catch (error) {
        logger.warn('conv:join failed', { userId, deviceId, convId, error: error.message });
        return reply({ success: false, code: 'INTERNAL_ERROR' });
      }
    });

    socket.on('conv:leave', (data) => {
      const convId = typeof data === 'string' ? data : data?.conversationId;
      if (convId) {
        socket.leave(`conv:${convId}`);
      }
    });

    logger.info('Device connected via Socket.IO', {
      userId,
      deviceId,
      socketId: socket.id,
    });

    /**
     * Real-time 1-to-1 Olm Message Send
     */
    socket.on('msg:send', async (data, callback) => {
      try {
        const {
          conversationId,
          recipientUserId,
          recipientDeviceId,
          olmPayload,
          clientMessageId,
          tempId,
        } = data || {};

        // 1. Validate envelope presence
        if (!conversationId || !mongoose.Types.ObjectId.isValid(conversationId)) {
          const err = { success: false, message: 'Valid conversationId required', code: 'INVALID_CONVERSATION_ID' };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, ...err });
        }

        if (!recipientUserId || !mongoose.Types.ObjectId.isValid(recipientUserId)) {
          const err = { success: false, message: 'Valid recipientUserId required', code: 'INVALID_RECIPIENT_ID' };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, ...err });
        }

        if (!recipientDeviceId || typeof recipientDeviceId !== 'string' || !recipientDeviceId.trim()) {
          const err = { success: false, message: 'Valid recipientDeviceId required', code: 'INVALID_RECIPIENT_DEVICE_ID' };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, ...err });
        }

        // 2. Validate client message idempotency identifier (UUID or 8-128 chars alphanumeric/dash/underscore)
        const CLIENT_MSG_ID_REGEX = /^[a-zA-Z0-9_-]{8,128}$/;
        if (
          !clientMessageId ||
          typeof clientMessageId !== 'string' ||
          !CLIENT_MSG_ID_REGEX.test(clientMessageId.trim())
        ) {
          const err = {
            success: false,
            message: 'clientMessageId is required and must be an alphanumeric string between 8 and 128 characters.',
            code: 'INVALID_CLIENT_MESSAGE_ID',
          };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, ...err });
        }
        const cleanClientMsgId = clientMessageId.trim();

        // 3. Validate cryptographic payload (Strictly NO plaintext fallback)
        if (
          !olmPayload ||
          typeof olmPayload !== 'object' ||
          (olmPayload.messageType !== 0 && olmPayload.messageType !== 1) ||
          typeof olmPayload.ciphertext !== 'string' ||
          !olmPayload.ciphertext.trim()
        ) {
          const err = {
            success: false,
            message: 'E2EE olmPayload with messageType (0 or 1) and ciphertext is required.',
            code: 'E2EE_ENVELOPE_REQUIRED',
          };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, clientMessageId: cleanClientMsgId, ...err });
        }

        // 4. Strict ciphertext size validation (Maximum 64 KB = 65,536 bytes UTF-8)
        const CIPHERTEXT_MAX_BYTES = 64 * 1024;
        const cipherByteLength = Buffer.byteLength(olmPayload.ciphertext, 'utf8');
        if (cipherByteLength > CIPHERTEXT_MAX_BYTES) {
          const err = {
            success: false,
            message: `Ciphertext payload exceeds 64KB limit (${cipherByteLength} bytes).`,
            code: 'CIPHERTEXT_TOO_LARGE',
          };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, clientMessageId: cleanClientMsgId, ...err });
        }

        // 5. Verify conversation membership
        const conversation = await Conversation.findOne({
          _id: conversationId,
          participants: { $all: [userId, recipientUserId] },
        });

        if (!conversation) {
          const err = {
            success: false,
            message: 'Conversation not found or participant authorization failed.',
            code: 'CONVERSATION_AUTH_FAILED',
          };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, clientMessageId: cleanClientMsgId, ...err });
        }

        // 6. Verify sender device is still active
        const senderDevice = await UserDevice.findOne({ deviceId, userId, isActive: true });
        if (!senderDevice) {
          const err = { success: false, message: 'Sender device has been revoked', code: 'DEVICE_REVOKED' };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, clientMessageId: cleanClientMsgId, ...err });
        }

        // 6b. Verify the recipient device belongs to the recipient and is active.
        // Without this, ciphertext could be persisted for placeholder or foreign
        // device IDs and would never be delivered or decryptable.
        const recipientDevice = await UserDevice.exists({
          deviceId: recipientDeviceId.trim(),
          userId: recipientUserId,
          isActive: true,
        });
        if (!recipientDevice) {
          const err = {
            success: false,
            message: 'Recipient device is not registered or no longer active. Refresh the recipient key bundle and retry.',
            code: 'RECIPIENT_DEVICE_NOT_FOUND',
          };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, clientMessageId: cleanClientMsgId, ...err });
        }

        // 7. Retrieve sender's registered public identity keys (server-authoritative, cannot be spoofed)
        const senderKeyBundle = await DeviceKeyBundle.findOne({
          deviceId,
          userId,
        }).select('identityKeys bundleSignature');

        if (
          !senderKeyBundle ||
          !senderKeyBundle.identityKeys?.curve25519 ||
          !senderKeyBundle.identityKeys?.ed25519
        ) {
          const err = {
            success: false,
            message: 'Sender device has not published a valid public key bundle.',
            code: 'SENDER_KEY_BUNDLE_REQUIRED',
          };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', { tempId, clientMessageId: cleanClientMsgId, ...err });
        }

        // 8. Commit message envelope to database with atomic deduplication
        let envelope;
        let isDuplicate = false;

        try {
          envelope = await MessageEnvelope.create({
            version: 1,
            clientMessageId: cleanClientMsgId,
            conversationId,
            senderUserId: userId,
            senderDeviceId: deviceId,
            senderIdentityKey: senderKeyBundle.identityKeys.curve25519,
            senderSigningKey: senderKeyBundle.identityKeys.ed25519,
            recipientUserId,
            recipientDeviceId: recipientDeviceId.trim(),
            olmPayload: {
              messageType: olmPayload.messageType,
              ciphertext: olmPayload.ciphertext.trim(),
            },
            serverReceivedAt: new Date(),
          });
        } catch (dbErr) {
          if (dbErr.code === 11000 || (dbErr.name === 'MongoServerError' && dbErr.code === 11000)) {
            // Duplicate clientMessageId for this conversation & sender
            envelope = await MessageEnvelope.findOne({
              conversationId,
              senderUserId: userId,
              clientMessageId: cleanClientMsgId,
            });
            if (envelope) {
              isDuplicate = true;
            } else {
              throw dbErr;
            }
          } else {
            throw dbErr;
          }
        }

        // If duplicate submission: return original message ack without duplicate relay
        if (isDuplicate) {
          const duplicateAck = {
            success: true,
            tempId,
            messageId: envelope._id.toString(),
            clientMessageId: envelope.clientMessageId,
            conversationId: conversationId.toString(),
            serverReceivedAt: envelope.serverReceivedAt.toISOString(),
            isDuplicate: true,
          };
          if (typeof callback === 'function') callback(duplicateAck);
          return socket.emit('msg:ack', duplicateAck);
        }

        // Update conversation metadata
        Conversation.updateOne(
          { _id: conversationId },
          {
            $set: {
              lastMessageAt: envelope.serverReceivedAt,
              lastMessageSenderId: userId,
            },
          }
        ).catch(() => {});

        // 9. Relay ciphertext envelope to recipient device room, user room, and active conversation room
        const receivePayload = {
          messageId: envelope._id.toString(),
          clientMessageId: envelope.clientMessageId,
          conversationId: conversationId.toString(),
          senderUserId: userId.toString(),
          senderDeviceId: deviceId,
          senderIdentityKey: envelope.senderIdentityKey,
          senderSigningKey: envelope.senderSigningKey,
          recipientUserId: recipientUserId.toString(),
          recipientDeviceId: recipientDeviceId.trim(),
          olmPayload: envelope.olmPayload,
          serverReceivedAt: envelope.serverReceivedAt.toISOString(),
        };

        // Olm ciphertext is encrypted for exactly one device, so it is relayed
        // only to that device's room. Broadcasting to user/conversation rooms
        // made every other socket receive (and fail to decrypt) the envelope.
        // If the device is offline the envelope stays persisted with
        // deliveredAt = null and is fetched via GET /api/chat/messages/pending.
        io.to(`device:${recipientDeviceId.trim()}`).emit('msg:receive', receivePayload);

        // 10. Acknowledge transmission to sender
        const ackData = {
          success: true,
          tempId,
          messageId: envelope._id.toString(),
          clientMessageId: envelope.clientMessageId,
          conversationId: conversationId.toString(),
          serverReceivedAt: envelope.serverReceivedAt.toISOString(),
          isDuplicate: false,
        };

        if (typeof callback === 'function') callback(ackData);
        socket.emit('msg:ack', ackData);
      } catch (error) {
        logger.error('Error during msg:send processing', { userId, deviceId, error: error.message });
        const err = { success: false, message: 'Unable to process message', code: 'INTERNAL_ERROR' };
        if (typeof callback === 'function') callback(err);
        socket.emit('msg:error', err);
      }
    });

    /**
     * Delivery Receipt Acknowledgment
     */
    socket.on('msg:delivered', async (data) => {
      try {
        const { messageId } = data || {};
        if (!messageId || !mongoose.Types.ObjectId.isValid(messageId)) return;

        const envelope = await MessageEnvelope.findOneAndUpdate(
          { _id: messageId, recipientDeviceId: deviceId },
          { $set: { deliveredAt: new Date() } },
          { new: true }
        );

        if (envelope) {
          io.to(`device:${envelope.senderDeviceId}`).emit('msg:delivery_receipt', {
            messageId: envelope._id.toString(),
            conversationId: envelope.conversationId.toString(),
            deliveredAt: envelope.deliveredAt.toISOString(),
          });
        }
      } catch (_) {}
    });

    /**
     * Read Receipt Acknowledgment
     */
    socket.on('msg:read', async (data) => {
      try {
        const { messageId } = data || {};
        if (!messageId || !mongoose.Types.ObjectId.isValid(messageId)) return;

        const envelope = await MessageEnvelope.findOneAndUpdate(
          { _id: messageId, recipientDeviceId: deviceId },
          { $set: { readAt: new Date() } },
          { new: true }
        );

        if (envelope) {
          io.to(`device:${envelope.senderDeviceId}`).emit('msg:read_receipt', {
            messageId: envelope._id.toString(),
            conversationId: envelope.conversationId.toString(),
            readAt: envelope.readAt.toISOString(),
          });
        }
      } catch (_) {}
    });

    socket.on('disconnect', (reason) => {
      logger.info('Device disconnected from Socket.IO', {
        userId,
        deviceId,
        reason,
      });
    });

    socket.on('error', (err) => {
      logger.warn('Socket error encountered', {
        userId,
        deviceId,
        error: err.message,
      });
    });
  });

  return io;
}

function getIo() {
  return io;
}

/**
 * Forcibly disconnects any active socket associated with a specific device.
 * Used upon device revocation or single-active-device eviction.
 */
function evictDevice(deviceId, reason = 'Session terminated') {
  if (!io) return;
  const room = `device:${deviceId}`;
  io.to(room).emit('session:terminated', {
    deviceId,
    reason,
    timestamp: new Date().toISOString(),
  });
  io.in(room).disconnectSockets(true);
}

/**
 * Forcibly disconnects all sockets associated with a user.
 */
function evictUser(userId, reason = 'Account signed out') {
  if (!io) return;
  const room = `user:${userId}`;
  io.to(room).emit('session:terminated', {
    userId,
    reason,
    timestamp: new Date().toISOString(),
  });
  io.in(room).disconnectSockets(true);
}

module.exports = {
  initSocket,
  getIo,
  evictDevice,
  evictUser,
};
