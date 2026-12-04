const mongoose = require('mongoose');
const Conversation = require('../models/Conversation');
const MessageEnvelope = require('../models/MessageEnvelope');
const User = require('../models/User');
const logger = require('../config/logger');
const { getIo } = require('../services/socketService');
const { RelayRejection, relayDirectMessage } = require('../services/directMessageRelay');

/**
 * Find or create a direct (1-to-1) conversation between the authenticated user and another user.
 */
async function getOrCreateDirectConversation(req, res) {
  const { recipientUserId } = req.body;

  if (!recipientUserId || !mongoose.Types.ObjectId.isValid(recipientUserId)) {
    return res.status(400).json({
      success: false,
      message: 'A valid recipientUserId is required.',
      code: 'INVALID_RECIPIENT_ID',
    });
  }

  if (recipientUserId.toString() === req.userId.toString()) {
    return res.status(400).json({
      success: false,
      message: 'Cannot create a direct conversation with yourself.',
      code: 'SELF_CONVERSATION_FORBIDDEN',
    });
  }

  try {
    const recipient = await User.findById(recipientUserId).select('username studioName logoUrl');
    if (!recipient) {
      return res.status(404).json({
        success: false,
        message: 'Recipient user does not exist.',
        code: 'USER_NOT_FOUND',
      });
    }

    const conversation = await Conversation.findOrCreateDirectConversation(
      req.userId,
      recipientUserId,
    );

    await conversation.populate('participants', 'username studioName ownerName logoUrl');

    return res.status(200).json({
      success: true,
      conversation,
    });
  } catch (error) {
    logger.error('Failed to get or create direct conversation', {
      userId: req.userId,
      recipientUserId,
      error: error.message,
    });
    return res.status(500).json({
      success: false,
      message: 'Unable to start conversation.',
      code: 'INTERNAL_ERROR',
    });
  }
}

/**
 * List all conversations where the authenticated user is a participant.
 */
async function listConversations(req, res) {
  try {
    const conversations = await Conversation.find({
      participants: req.userId,
      isArchived: false,
    })
      .sort({ lastMessageAt: -1 })
      .populate('participants', 'username studioName ownerName logoUrl')
      .populate('lastMessageSenderId', 'username');

    return res.status(200).json({
      success: true,
      conversations,
    });
  } catch (error) {
    logger.error('Failed to list conversations', { userId: req.userId, error: error.message });
    return res.status(500).json({
      success: false,
      message: 'Unable to fetch conversations.',
      code: 'INTERNAL_ERROR',
    });
  }
}

/**
 * Retrieve paginated encrypted message envelopes for an active conversation.
 * Requires caller to be an active participant.
 */
async function getConversationMessages(req, res) {
  const { conversationId } = req.params;
  const { limit = 50, before } = req.query;

  if (!conversationId || !mongoose.Types.ObjectId.isValid(conversationId)) {
    return res.status(400).json({
      success: false,
      message: 'Valid conversationId is required.',
      code: 'INVALID_CONVERSATION_ID',
    });
  }

  try {
    // 1. Verify caller is a participant in this conversation
    const conversation = await Conversation.findOne({
      _id: conversationId,
      participants: req.userId,
    }).select('_id participants');

    if (!conversation) {
      return res.status(404).json({
        success: false,
        message: 'Conversation not found or access denied.',
        code: 'CONVERSATION_ACCESS_DENIED',
      });
    }

    // 2. Build query with cursor pagination
    const query = { conversationId };
    if (before && mongoose.Types.ObjectId.isValid(before)) {
      query._id = { $lt: new mongoose.Types.ObjectId(before) };
    }

    const parsedLimit = Math.min(Math.max(parseInt(limit, 10) || 50, 1), 100);

    const envelopes = await MessageEnvelope.find(query)
      .sort({ _id: -1 })
      .limit(parsedLimit);

    return res.status(200).json({
      success: true,
      messages: envelopes.map((e) => e.toClientJSON()),
      hasMore: envelopes.length === parsedLimit,
    });
  } catch (error) {
    logger.error('Failed to fetch conversation messages', {
      userId: req.userId,
      conversationId,
      error: error.message,
    });
    return res.status(500).json({
      success: false,
      message: 'Unable to fetch messages.',
      code: 'INTERNAL_ERROR',
    });
  }
}

/**
 * POST /api/chat/conversations/:conversationId/messages
 * Same blind relay as socket `msg:send`. Used when the sender has no live socket.
 */
async function postDirectMessage(req, res) {
  try {
    const ack = await relayDirectMessage({
      io: getIo(),
      userId: req.userId,
      deviceId: req.deviceId,
      data: {
        ...(req.body || {}),
        conversationId: req.params.conversationId,
      },
    });
    return res.status(ack.isDuplicate ? 200 : 201).json(ack);
  } catch (error) {
    if (error instanceof RelayRejection) {
      return res.status(error.status).json({
        success: false,
        message: error.message,
        code: error.code,
      });
    }
    logger.error('Failed to relay direct message', {
      userId: req.userId,
      conversationId: req.params.conversationId,
      error: error.message,
    });
    return res.status(500).json({
      success: false,
      message: 'Unable to send message.',
      code: 'INTERNAL_ERROR',
    });
  }
}

async function getUserChatProfile(req, res) {
  try {
    const { userId } = req.params;
    if (!userId) {
      return res.status(400).json({ success: false, message: 'User ID is required' });
    }
    const user = await userRepository.findById(userId);
    if (!user) {
      return res.status(404).json({ success: false, message: 'User not found' });
    }
    return res.status(200).json({
      success: true,
      user: {
        id: user._id ? user._id.toString() : user.id,
        username: user.username,
        studioName: user.studioName || '',
        ownerName: user.ownerName || '',
        city: user.city || '',
        logoUrl: user.logoUrl || '',
      },
    });
  } catch (error) {
    logger.error('Failed to get user chat profile', { error: error.message });
    return res.status(500).json({ success: false, message: error.message });
  }
}

module.exports = {
  getOrCreateDirectConversation,
  listConversations,
  getConversationMessages,
  postDirectMessage,
  getUserChatProfile,
};
