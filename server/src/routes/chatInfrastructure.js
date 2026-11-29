const express = require('express');
const { rateLimit } = require('express-rate-limit');
const { requireAuth } = require('../middleware/auth');
const { requireActiveDevice } = require('../middleware/deviceAuth');
const {
  registerDevice,
  listDevices,
  revokeDevice,
} = require('../controllers/deviceController');
const {
  publishKeyBundle,
  claimKeyBundle,
  getKeyCounts,
  getDeviceIdentityKeys,
} = require('../controllers/keysController');
const {
  getOrCreateDirectConversation,
  listConversations,
  getConversationMessages,
  getUserChatProfile,
} = require('../controllers/conversationController');

const router = express.Router();

// Dedicated rate limiter for chat infrastructure: 60 requests per minute
const chatInfraRateLimit = rateLimit({
  windowMs: 60 * 1000,
  limit: 60,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: {
    success: false,
    message: 'Too many chat requests. Please try again in a moment.',
    code: 'RATE_LIMIT_EXCEEDED',
  },
});

router.use(chatInfraRateLimit);
router.use(requireAuth);

// Device management endpoints
router.post('/devices/register', registerDevice);
router.get('/devices', listDevices);
router.delete('/devices/:deviceId', revokeDevice);

// Key management endpoints (require verified active device)
router.post('/keys/publish', requireActiveDevice, publishKeyBundle);
router.get('/keys/counts', requireActiveDevice, getKeyCounts);
router.post('/keys/claim/:userId', requireActiveDevice, claimKeyBundle);
router.get('/keys/devices/:deviceId', requireActiveDevice, getDeviceIdentityKeys);

// Conversation & Message history endpoints
router.get('/users/:userId', getUserChatProfile);
router.post('/conversations/direct', getOrCreateDirectConversation);
router.get('/conversations', listConversations);
router.get(
  '/conversations/:conversationId/messages',
  requireActiveDevice,
  getConversationMessages,
);

module.exports = router;
