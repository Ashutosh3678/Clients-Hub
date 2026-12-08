const fs = require('fs');
const path = require('path');
const { randomBytes } = require('crypto');
const express = require('express');
const multer = require('multer');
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
  postDirectMessage,
  getUserChatProfile,
} = require('../controllers/conversationController');

const {
  listPendingMessages,
  uploadMedia,
  downloadMedia,
  submitReport,
  registerPushToken,
  unregisterPushToken,
  searchPlaces,
  reverseGeocode,
} = require('../controllers/chatSupportController');

const router = express.Router();

// Encrypted attachment blobs are opaque ciphertext; 25 MB matches the client cap.
const mediaUpload = multer({
  storage: multer.diskStorage({
    destination: (_req, _file, cb) => {
      const dir = path.join(__dirname, '..', '..', 'uploads');
      fs.mkdirSync(dir, { recursive: true });
      cb(null, dir);
    },
    filename: (_req, _file, cb) => cb(null, `chat-${Date.now()}-${randomBytes(12).toString('hex')}.dat`),
  }),
  limits: { fileSize: 25 * 1024 * 1024, files: 1 },
}).single('ciphertext');

function handleMediaUpload(req, res, next) {
  mediaUpload(req, res, (error) => {
    if (error) {
      const tooLarge = error.code === 'LIMIT_FILE_SIZE';
      return res.status(tooLarge ? 413 : 400).json({
        success: false,
        message: tooLarge ? 'Attachment is larger than 25 MB.' : 'Invalid attachment upload.',
      });
    }
    return next();
  });
}

const reportRateLimit = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 10,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { success: false, message: 'Too many reports. Please try again later.' },
});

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
router.post(
  '/conversations/:conversationId/messages',
  requireActiveDevice,
  postDirectMessage,
);

// Offline delivery: undelivered ciphertext for the calling device
router.get('/messages/pending', requireActiveDevice, listPendingMessages);

// Encrypted media (ciphertext only)
router.post('/media/upload', handleMediaUpload, uploadMedia);
router.get('/media/download/:name', downloadMedia);

// User-consented message reports
router.post('/reports/submit', reportRateLimit, submitReport);

// Push token lifecycle
router.post('/notifications/register-token', registerPushToken);
router.post('/notifications/unregister-token', unregisterPushToken);

// Google Maps Places & Reverse Geocoding for chat location sharing
router.get('/places/search', searchPlaces);
router.get('/places/reverse', reverseGeocode);

module.exports = router;
