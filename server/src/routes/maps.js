'use strict';

const express = require('express');
const { rateLimit } = require('express-rate-limit');
const { requireAuth } = require('../middleware/auth');
const maps = require('../services/mapsService');
const logger = require('../config/logger');

const router = express.Router();

// Every call costs Maps quota, so only signed-in users, and rate limited.
router.use(requireAuth);
router.use(rateLimit({
  windowMs: 60 * 1000,
  limit: 120,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  keyGenerator: (req) => req.userId,
  message: { success: false, message: 'Too many location requests. Please slow down.' },
}));

const SESSION_TOKEN = /^[A-Za-z0-9_-]{8,64}$/;

function num(value) {
  if (value === undefined || value === null || value === '') return undefined;
  const n = Number(value);
  return Number.isFinite(n) ? n : undefined;
}

function token(value) {
  const t = String(value || '');
  return SESSION_TOKEN.test(t) ? t : undefined;
}

function wrap(handler) {
  return async (req, res) => {
    try {
      return await handler(req, res);
    } catch (error) {
      logger.warn('Maps request failed', { path: req.path, status: error.status, error: error.message });
      const status = error.status === 403 || error.status === 400 ? 502 : 503;
      return res.status(status).json({
        success: false,
        message: 'Location service is unavailable right now. Please try again.',
      });
    }
  };
}

/** Which provider is active (lets the app show "Powered by Google"). */
router.get('/status', (_req, res) => {
  res.json({ success: true, provider: maps.isGoogleConfigured() ? 'google' : 'osm' });
});

router.get('/autocomplete', wrap(async (req, res) => {
  const q = String(req.query.q || '').slice(0, 200);
  const result = await maps.autocomplete(q, {
    sessionToken: token(req.query.sessionToken),
    lat: num(req.query.lat),
    lng: num(req.query.lng),
  });
  res.json({ success: true, ...result });
}));

router.get('/place/:placeId', wrap(async (req, res) => {
  const place = await maps.placeDetails(req.params.placeId, { sessionToken: token(req.query.sessionToken) });
  if (!place) return res.status(404).json({ success: false, message: 'Place not found.' });
  return res.json({ success: true, place });
}));

router.get('/geocode', wrap(async (req, res) => {
  const q = String(req.query.q || '').slice(0, 300);
  if (!q.trim()) return res.status(400).json({ success: false, message: 'q is required.' });
  const place = await maps.geocode(q, { lat: num(req.query.lat), lng: num(req.query.lng) });
  if (!place) return res.status(404).json({ success: false, message: 'No matching location found.' });
  return res.json({ success: true, place });
}));

router.get('/reverse', wrap(async (req, res) => {
  const lat = num(req.query.lat);
  const lng = num(req.query.lng);
  if (lat === undefined || lng === undefined) {
    return res.status(400).json({ success: false, message: 'lat and lng are required.' });
  }
  const place = await maps.reverseGeocode(lat, lng);
  if (!place) return res.status(404).json({ success: false, message: 'No address found for this point.' });
  return res.json({ success: true, place });
}));

router.get('/route', wrap(async (req, res) => {
  const routeInfo = await maps.route({
    originLat: num(req.query.originLat),
    originLng: num(req.query.originLng),
    destLat: num(req.query.destLat),
    destLng: num(req.query.destLng),
    mode: String(req.query.mode || 'drive'),
  });
  // 200 with route:null when Google isn't configured; the app then shows
  // straight-line distance instead.
  return res.json({ success: true, route: routeInfo });
}));

module.exports = router;
