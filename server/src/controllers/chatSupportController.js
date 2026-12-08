const fs = require('fs');
const path = require('path');
const { randomBytes } = require('crypto');
const mongoose = require('mongoose');

const Conversation = require('../models/Conversation');
const MessageEnvelope = require('../models/MessageEnvelope');
const MessageReport = require('../models/MessageReport');
const UserDevice = require('../models/UserDevice');
const { uploadToCloudinary } = require('../config/cloudinary');
const logger = require('../config/logger');

const PENDING_PAGE_LIMIT = 200;
const MEDIA_DIR = path.join(__dirname, '..', '..', 'uploads', 'chat-media');
const MEDIA_NAME_REGEX = /^enc_[a-f0-9]{32}\.bin$/;
// Must match ReportReason in mobile/lib/app/models/reported_message_payload.dart
const REPORT_REASONS = new Set(['spam', 'harassment', 'abuse', 'inappropriate', 'other']);

function cloudinaryConfigured() {
  return Boolean(
    process.env.CLOUDINARY_CLOUD_NAME &&
      process.env.CLOUDINARY_API_KEY &&
      process.env.CLOUDINARY_API_SECRET,
  );
}

function shortString(value, max) {
  return typeof value === 'string' ? value.trim().slice(0, max) : '';
}

/**
 * GET /api/chat/messages/pending
 * Returns ciphertext envelopes addressed to the caller's active device that
 * have not been delivered yet, oldest first. Clients call this on every
 * (re)connect so messages sent while they were offline are never missed.
 * Envelopes stay pending until the device emits msg:delivered for them.
 */
async function listPendingMessages(req, res) {
  const query = {
    recipientUserId: req.userId,
    recipientDeviceId: req.deviceId,
    deliveredAt: null,
  };
  if (req.query.after && mongoose.Types.ObjectId.isValid(req.query.after)) {
    query._id = { $gt: new mongoose.Types.ObjectId(String(req.query.after)) };
  }

  const envelopes = await MessageEnvelope.find(query)
    .sort({ _id: 1 })
    .limit(PENDING_PAGE_LIMIT);

  return res.json({
    success: true,
    messages: envelopes.map((envelope) => ({
      ...envelope.toClientJSON(),
      // Same key the socket relay uses, so clients can share one code path.
      messageId: envelope._id.toString(),
    })),
    hasMore: envelopes.length === PENDING_PAGE_LIMIT,
  });
}

/**
 * POST /api/chat/media/upload  (multipart field: "ciphertext")
 * Stores an already-encrypted attachment blob. The server only ever sees
 * opaque bytes; the AES key travels inside the E2EE message payload.
 */
async function uploadMedia(req, res) {
  if (!req.file) {
    return res.status(400).json({ success: false, message: 'Attach the encrypted file as "ciphertext".' });
  }

  const opaqueId = `enc_${randomBytes(16).toString('hex')}`;
  const opaqueName = `${opaqueId}.bin`;

  try {
    if (cloudinaryConfigured()) {
      const result = await uploadToCloudinary(req.file.path, {
        folder: `lumen_studio/chat_media/${req.userId}`,
        resource_type: 'raw',
        public_id: opaqueId,
        transformation: undefined,
      });
      return res.status(201).json({ success: true, url: result.secure_url });
    }

    if (process.env.NODE_ENV === 'production') {
      fs.unlink(req.file.path, () => {});
      return res.status(503).json({ success: false, message: 'Media storage is not configured.' });
    }

    // Development fallback: keep the blob on local disk.
    fs.mkdirSync(MEDIA_DIR, { recursive: true });
    fs.renameSync(req.file.path, path.join(MEDIA_DIR, opaqueName));
    const origin = `${req.protocol}://${req.get('host')}`;
    return res.status(201).json({ success: true, url: `${origin}/api/chat/media/download/${opaqueName}` });
  } catch (error) {
    if (req.file?.path && fs.existsSync(req.file.path)) fs.unlink(req.file.path, () => {});
    logger.error('Encrypted media upload failed', logger.fromRequest(req, error));
    return res.status(500).json({ success: false, message: 'Unable to upload the attachment.' });
  }
}

/**
 * GET /api/chat/media/download/:name
 * Serves a locally stored ciphertext blob (development fallback only).
 */
async function downloadMedia(req, res) {
  const name = String(req.params.name || '');
  if (!MEDIA_NAME_REGEX.test(name)) {
    return res.status(404).json({ success: false, message: 'Attachment not found.' });
  }
  const filePath = path.join(MEDIA_DIR, name);
  if (!fs.existsSync(filePath)) {
    return res.status(404).json({ success: false, message: 'Attachment not found.' });
  }
  res.type('application/octet-stream');
  return res.sendFile(filePath);
}

/**
 * POST /api/chat/reports/submit
 * Stores a user-consented message report. Only participants of the
 * conversation may report messages in it.
 */
async function submitReport(req, res) {
  const body = req.body || {};
  const reportId = shortString(body.reportId, 128);
  const conversationId = shortString(body.conversationId, 128);
  const senderUserId = shortString(body.senderUserId, 128);
  const reason = shortString(body.reason, 64);

  if (!reportId || !conversationId || !senderUserId || !REPORT_REASONS.has(reason)) {
    return res.status(400).json({ success: false, message: 'reportId, conversationId, senderUserId and a valid reason are required.' });
  }
  if (body.userConsentGranted !== true) {
    return res.status(400).json({ success: false, message: 'Reporting requires explicit user consent.' });
  }
  if (senderUserId === String(req.userId)) {
    return res.status(400).json({ success: false, message: 'You cannot report your own message.' });
  }
  if (mongoose.Types.ObjectId.isValid(conversationId)) {
    const isMember = await Conversation.exists({ _id: conversationId, participants: req.userId });
    if (!isMember) {
      return res.status(403).json({ success: false, message: 'You can only report messages in your own conversations.' });
    }
  }

  const messageTimestamp = body.messageTimestamp ? new Date(body.messageTimestamp) : null;
  try {
    await MessageReport.create({
      reportId,
      reporterUserId: req.userId,
      conversationId,
      messageId: shortString(body.messageId, 128),
      senderUserId,
      senderDeviceId: shortString(body.senderDeviceId, 128),
      reason,
      messageTimestamp: messageTimestamp && !Number.isNaN(messageTimestamp.getTime()) ? messageTimestamp : null,
      messageBody: typeof body.messageBody === 'string' ? body.messageBody.slice(0, 8000) : null,
      additionalComments: typeof body.additionalComments === 'string' ? body.additionalComments.slice(0, 2000) : null,
      hasAttachment: body.hasAttachment === true,
    });
  } catch (error) {
    if (error && error.code === 11000) {
      return res.status(200).json({ success: true, duplicate: true });
    }
    throw error;
  }

  logger.info('Chat message reported', { reporterUserId: req.userId, conversationId, reason });
  return res.status(201).json({ success: true });
}

/**
 * POST /api/chat/notifications/register-token
 * Attaches an FCM/APNs token to one of the caller's own devices.
 */
async function registerPushToken(req, res) {
  const token = shortString(req.body?.token, 4096);
  const deviceId = shortString(req.body?.deviceId, 128);
  const platform = shortString(req.body?.platform, 16).toLowerCase();
  if (!token || !deviceId) {
    return res.status(400).json({ success: false, message: 'token and deviceId are required.' });
  }

  const field = platform === 'ios' ? 'apnsPushToken' : 'fcmPushToken';
  const device = await UserDevice.findOneAndUpdate(
    { deviceId, userId: req.userId, isActive: true },
    { $set: { [field]: token } },
    { new: true },
  );
  if (!device) {
    return res.status(404).json({ success: false, message: 'Device is not registered for this account.' });
  }
  return res.json({ success: true });
}

/**
 * POST /api/chat/notifications/unregister-token
 * Clears push tokens from one of the caller's own devices (logout cleanup).
 */
async function unregisterPushToken(req, res) {
  const deviceId = shortString(req.body?.deviceId, 128);
  if (!deviceId) {
    return res.status(400).json({ success: false, message: 'deviceId is required.' });
  }
  await UserDevice.updateOne(
    { deviceId, userId: req.userId },
    { $set: { apnsPushToken: null, fcmPushToken: null } },
  );
  return res.json({ success: true });
}

/**
 * GET /api/chat/places/search?q=...&lat=...&lng=...
 * Searches places via Google Places Text Search API (using GOOGLE_MAPS_API_KEY)
 * with Photon OSM fallback if the key is not configured.
 */
async function searchPlaces(req, res) {
  const query = shortString(req.query?.q, 200);
  if (query.length < 2) {
    return res.json({ success: true, places: [] });
  }

  const lat = Number(req.query?.lat);
  const lng = Number(req.query?.lng);
  const hasCoords = Number.isFinite(lat) && Number.isFinite(lng);
  const apiKey = process.env.GOOGLE_MAPS_API_KEY;

  if (apiKey) {
    try {
      const params = new URLSearchParams({
        query,
        key: apiKey,
      });
      if (hasCoords) {
        params.set('location', `${lat},${lng}`);
        params.set('radius', '50000');
      }
      const url = `https://maps.googleapis.com/maps/api/place/textsearch/json?${params.toString()}`;
      const resp = await fetch(url, { signal: AbortSignal.timeout(6000) });
      if (resp.ok) {
        const data = await resp.json();
        if (Array.isArray(data.results) && data.results.length > 0) {
          const places = data.results.slice(0, 8).map((item) => ({
            name: item.name || item.formatted_address || query,
            address: item.formatted_address || item.name || '',
            latitude: item.geometry?.location?.lat,
            longitude: item.geometry?.location?.lng,
          })).filter((p) => Number.isFinite(p.latitude) && Number.isFinite(p.longitude));
          return res.json({ success: true, source: 'google_maps', places });
        }
      }
    } catch (err) {
      logger.warn('Google Places search failed, falling back', { error: err.message });
    }
  }

  // Fallback to Photon OSM
  try {
    const base = process.env.PHOTON_API_URL || 'https://photon.komoot.io/api';
    let url = `${base}/?q=${encodeURIComponent(query)}&limit=6`;
    if (hasCoords) url += `&lat=${lat}&lon=${lng}`;
    const resp = await fetch(url, { signal: AbortSignal.timeout(5000) });
    if (resp.ok) {
      const data = await resp.json();
      const features = Array.isArray(data.features) ? data.features : [];
      const places = features.map((f) => {
        const coords = f.geometry?.coordinates || [0, 0];
        const props = f.properties || {};
        const parts = [props.name, props.street, props.locality || props.district, props.city, props.state]
          .filter(Boolean);
        return {
          name: props.name || parts[0] || query,
          address: parts.join(', '),
          latitude: Number(coords[1]),
          longitude: Number(coords[0]),
        };
      }).filter((p) => Number.isFinite(p.latitude) && Number.isFinite(p.longitude) && p.latitude !== 0);
      return res.json({ success: true, source: 'photon', places });
    }
  } catch (_) {}

  return res.json({ success: true, places: [] });
}

/**
 * GET /api/chat/places/reverse?lat=...&lng=...
 * Resolves GPS coordinates to a human-readable address via Google Geocoding API.
 */
async function reverseGeocode(req, res) {
  const lat = Number(req.query?.lat);
  const lng = Number(req.query?.lng);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
    return res.status(400).json({ success: false, message: 'Valid lat and lng are required.' });
  }

  const apiKey = process.env.GOOGLE_MAPS_API_KEY;
  if (apiKey) {
    try {
      const url = `https://maps.googleapis.com/maps/api/geocode/json?latlng=${lat},${lng}&key=${apiKey}`;
      const resp = await fetch(url, { signal: AbortSignal.timeout(6000) });
      if (resp.ok) {
        const data = await resp.json();
        const first = Array.isArray(data.results) ? data.results[0] : null;
        if (first?.formatted_address) {
          return res.json({
            success: true,
            source: 'google_maps',
            address: first.formatted_address,
          });
        }
      }
    } catch (err) {
      logger.warn('Google reverse geocode failed', { error: err.message });
    }
  }

  return res.json({ success: true, source: 'coordinates', address: null });
}

module.exports = {
  listPendingMessages,
  uploadMedia,
  downloadMedia,
  submitReport,
  registerPushToken,
  unregisterPushToken,
  searchPlaces,
  reverseGeocode,
};
