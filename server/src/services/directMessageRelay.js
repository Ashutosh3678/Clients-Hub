const mongoose = require('mongoose');
const Conversation = require('../models/Conversation');
const MessageEnvelope = require('../models/MessageEnvelope');
const UserDevice = require('../models/UserDevice');
const DeviceKeyBundle = require('../models/DeviceKeyBundle');
const logger = require('../config/logger');

const CLIENT_MSG_ID_REGEX = /^[a-zA-Z0-9_-]{8,128}$/;
const CIPHERTEXT_MAX_BYTES = 64 * 1024;

class RelayRejection extends Error {
  constructor(status, code, message, extras = {}) {
    super(message);
    this.status = status;
    this.code = code;
    this.extras = extras;
  }
}

/**
 * Persist one Olm ciphertext and relay it to the recipient device room.
 * Shared by the socket `msg:send` handler and the HTTP send fallback so a
 * message still arrives when the sender's socket is down.
 * Throws [RelayRejection] for validation and auth failures.
 */
async function relayDirectMessage({ io, userId, deviceId, data }) {
  const {
    conversationId,
    recipientUserId,
    recipientDeviceId,
    olmPayload,
    clientMessageId,
    tempId,
  } = data || {};

  if (!conversationId || !mongoose.Types.ObjectId.isValid(conversationId)) {
    throw new RelayRejection(400, 'INVALID_CONVERSATION_ID', 'Valid conversationId required', { tempId });
  }
  if (!recipientUserId || !mongoose.Types.ObjectId.isValid(recipientUserId)) {
    throw new RelayRejection(400, 'INVALID_RECIPIENT_ID', 'Valid recipientUserId required', { tempId });
  }
  if (!recipientDeviceId || typeof recipientDeviceId !== 'string' || !recipientDeviceId.trim()) {
    throw new RelayRejection(400, 'INVALID_RECIPIENT_DEVICE_ID', 'Valid recipientDeviceId required', { tempId });
  }
  if (
    !clientMessageId ||
    typeof clientMessageId !== 'string' ||
    !CLIENT_MSG_ID_REGEX.test(clientMessageId.trim())
  ) {
    throw new RelayRejection(
      400,
      'INVALID_CLIENT_MESSAGE_ID',
      'clientMessageId is required and must be an alphanumeric string between 8 and 128 characters.',
      { tempId },
    );
  }
  const cleanClientMsgId = clientMessageId.trim();

  if (
    !olmPayload ||
    typeof olmPayload !== 'object' ||
    (olmPayload.messageType !== 0 && olmPayload.messageType !== 1) ||
    typeof olmPayload.ciphertext !== 'string' ||
    !olmPayload.ciphertext.trim()
  ) {
    throw new RelayRejection(
      400,
      'E2EE_ENVELOPE_REQUIRED',
      'E2EE olmPayload with messageType (0 or 1) and ciphertext is required.',
      { tempId, clientMessageId: cleanClientMsgId },
    );
  }

  const cipherByteLength = Buffer.byteLength(olmPayload.ciphertext, 'utf8');
  if (cipherByteLength > CIPHERTEXT_MAX_BYTES) {
    throw new RelayRejection(
      413,
      'CIPHERTEXT_TOO_LARGE',
      `Ciphertext payload exceeds 64KB limit (${cipherByteLength} bytes).`,
      { tempId, clientMessageId: cleanClientMsgId },
    );
  }

  const conversation = await Conversation.findOne({
    _id: conversationId,
    participants: { $all: [userId, recipientUserId] },
  });
  if (!conversation) {
    throw new RelayRejection(
      403,
      'CONVERSATION_AUTH_FAILED',
      'Conversation not found or participant authorization failed.',
      { tempId, clientMessageId: cleanClientMsgId },
    );
  }

  const senderDevice = await UserDevice.findOne({ deviceId, userId, isActive: true });
  if (!senderDevice) {
    throw new RelayRejection(403, 'DEVICE_REVOKED', 'Sender device has been revoked', {
      tempId,
      clientMessageId: cleanClientMsgId,
    });
  }

  const recipientDevice = await UserDevice.exists({
    deviceId: recipientDeviceId.trim(),
    userId: recipientUserId,
    isActive: true,
  });
  if (!recipientDevice) {
    throw new RelayRejection(
      409,
      'RECIPIENT_DEVICE_NOT_FOUND',
      'Recipient device is not registered or no longer active. Refresh the recipient key bundle and retry.',
      { tempId, clientMessageId: cleanClientMsgId },
    );
  }

  const senderKeyBundle = await DeviceKeyBundle.findOne({
    deviceId,
    userId,
  }).select('identityKeys bundleSignature');
  if (
    !senderKeyBundle ||
    !senderKeyBundle.identityKeys?.curve25519 ||
    !senderKeyBundle.identityKeys?.ed25519
  ) {
    throw new RelayRejection(
      409,
      'SENDER_KEY_BUNDLE_REQUIRED',
      'Sender device has not published a valid public key bundle.',
      { tempId, clientMessageId: cleanClientMsgId },
    );
  }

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

  if (isDuplicate) {
    return {
      success: true,
      tempId,
      messageId: envelope._id.toString(),
      clientMessageId: envelope.clientMessageId,
      conversationId: conversationId.toString(),
      serverReceivedAt: envelope.serverReceivedAt.toISOString(),
      isDuplicate: true,
    };
  }

  Conversation.updateOne(
    { _id: conversationId },
    {
      $set: {
        lastMessageAt: envelope.serverReceivedAt,
        lastMessageSenderId: userId,
      },
    },
  ).catch(() => {});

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

  // Ciphertext is for exactly one device. If that device is offline the
  // envelope stays pending and is fetched via GET /api/chat/messages/pending.
  if (io) {
    io.to(`device:${recipientDeviceId.trim()}`).emit('msg:receive', receivePayload);
  } else {
    logger.warn('Direct message stored without a live socket relay', {
      userId,
      conversationId: conversationId.toString(),
    });
  }

  return {
    success: true,
    tempId,
    messageId: envelope._id.toString(),
    clientMessageId: envelope.clientMessageId,
    conversationId: conversationId.toString(),
    serverReceivedAt: envelope.serverReceivedAt.toISOString(),
    isDuplicate: false,
  };
}

module.exports = {
  RelayRejection,
  relayDirectMessage,
};
