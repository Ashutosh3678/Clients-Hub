const { Server } = require('socket.io');
const mongoose = require('mongoose');
const { socketAuthMiddleware } = require('../middleware/socketAuth');
const Conversation = require('../models/Conversation');
const MessageEnvelope = require('../models/MessageEnvelope');
const logger = require('../config/logger');
const { RelayRejection, relayDirectMessage } = require('./directMessageRelay');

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
        const ack = await relayDirectMessage({ io, userId, deviceId, data });
        if (typeof callback === 'function') callback(ack);
        socket.emit('msg:ack', ack);
      } catch (error) {
        if (error instanceof RelayRejection) {
          const err = {
            success: false,
            message: error.message,
            code: error.code,
            tempId: data?.tempId,
            clientMessageId: data?.clientMessageId,
            ...error.extras,
          };
          if (typeof callback === 'function') callback(err);
          return socket.emit('msg:error', err);
        }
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
