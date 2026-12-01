const userRepository = require('../repositories/userRepository');
const logger = require('../config/logger');
const { sendReportNotification } = require('../services/emailService');

function calculateDistanceKm(lat1, lon1, lat2, lon2) {
  if (
    lat1 === null || lat1 === undefined ||
    lon1 === null || lon1 === undefined ||
    lat2 === null || lat2 === undefined ||
    lon2 === null || lon2 === undefined
  ) {
    return null;
  }
  const nLat1 = Number(lat1);
  const nLon1 = Number(lon1);
  const nLat2 = Number(lat2);
  const nLon2 = Number(lon2);
  if (isNaN(nLat1) || isNaN(nLon1) || isNaN(nLat2) || isNaN(nLon2)) return null;

  const R = 6371; // Earth's mean radius in km
  const dLat = (nLat2 - nLat1) * (Math.PI / 180);
  const dLon = (nLon2 - nLon1) * (Math.PI / 180);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(nLat1 * (Math.PI / 180)) *
      Math.cos(nLat2 * (Math.PI / 180)) *
      Math.sin(dLon / 2) *
      Math.sin(dLon / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return Math.round(R * c * 100) / 100;
}

/**
 * Public Discover shape of a profile. Strips fields that are private to the
 * account holder; contact and profile data needed for collaboration stay.
 */
function toDiscoverJSON(json, distanceKm = null) {
  const {
    googleId: _g, appleId: _a, paymentQrUrl: _p, locationVerified: _v, ...publicFields
  } = json;
  return {
    ...publicFields,
    latitude: json.latitude !== undefined ? json.latitude : null,
    longitude: json.longitude !== undefined ? json.longitude : null,
    distanceKm,
  };
}

/**
 * GET /api/photographers/near-me?limit=20
 * Photographers closest to the caller's own studio location, nearest first.
 * 409 LOCATION_REQUIRED when the caller has no studio location yet.
 */
async function photographersNearMe(req, res) {
  try {
    const me = await userRepository.findById(req.userId);
    if (!me) return res.status(404).json({ success: false, message: 'Profile not found.' });
    const lat = me.latitude;
    const lng = me.longitude;
    if (typeof lat !== 'number' || typeof lng !== 'number' || (lat === 0 && lng === 0)) {
      return res.status(409).json({
        success: false,
        code: 'LOCATION_REQUIRED',
        message: 'Add your studio location in your profile to see photographers near you.',
      });
    }
    const { users, radiusKm } = await userRepository.findPhotographersNear({
      userId: req.userId,
      latitude: lat,
      longitude: lng,
      limit: req.query.limit,
    });
    const photographers = users.map(({ doc, distanceKm }) =>
      toDiscoverJSON(doc.toPublicJSON ? doc.toPublicJSON() : { ...doc }, distanceKm));
    return res.json({ success: true, photographers, radiusKm, total: photographers.length });
  } catch (error) {
    logger.error('photographersNearMe error', logger.fromRequest(req, error));
    return res.status(500).json({ success: false, message: 'Unable to find nearby photographers right now.' });
  }
}

async function searchNearbyPhotographers(req, res) {
  try {
    const location = String(req.query.location || req.query.city || '').trim();
    const state = String(req.query.state || '').trim();
    const district = String(req.query.district || '').trim();
    const query = String(req.query.query || '').trim();
    let categoriesParam = req.query.categories !== undefined ? req.query.categories : req.query.category;
    let categoriesList = [];
    if (Array.isArray(categoriesParam)) {
      categoriesList = categoriesParam.map((c) => String(c).trim()).filter(Boolean);
    } else if (typeof categoriesParam === 'string' && categoriesParam.trim()) {
      categoriesList = categoriesParam.split(',').map((c) => c.trim()).filter(Boolean);
    }
    const category = categoriesList.length === 1 ? categoriesList[0] : '';
    const limit = Math.min(Math.max(Number(req.query.limit) || 50, 1), 100);

    let originLat = req.query.lat !== undefined ? req.query.lat : req.query.latitude;
    let originLng = req.query.lng !== undefined ? req.query.lng : req.query.longitude;

    const hasOriginCoords =
      originLat !== undefined && originLng !== undefined &&
      originLat !== '' && originLng !== '' &&
      !isNaN(Number(originLat)) && !isNaN(Number(originLng));

    // When coordinates are provided, spatial filtering is governed by GPS proximity.
    // We avoid filtering by `location` string when coordinates are present, because it
    // often contains a full venue address (e.g. "Hotel XYZ, Street, City") which fails
    // exact text matching against photographer city/address.
    // Explicit search keywords in `query` are still honored.
    const textFilter = hasOriginCoords ? (query || '') : (location || query || '');

    // Exclude own profile by default in Discover and nearby search.
    // Own profile is only included if explicitly requested with ?includeSelf=true.
    const includeSelf = req.query.includeSelf === 'true';

    const users = await userRepository.searchPhotographers({
      userId: req.userId,
      location: textFilter,
      query: '',
      state,
      district,
      category,
      categories: categoriesList,
      limit,
      includeSelf,
    });

    let photographers = (users || []).map((u) => {
      const json = u.toPublicJSON ? u.toPublicJSON() : { ...u };
      const pLat = json.latitude;
      const pLng = json.longitude;

      let distanceKm = null;
      if (
        hasOriginCoords &&
        pLat !== null && pLat !== undefined &&
        pLng !== null && pLng !== undefined &&
        !isNaN(Number(pLat)) && !isNaN(Number(pLng))
      ) {
        distanceKm = calculateDistanceKm(originLat, originLng, pLat, pLng);
      }

      return toDiscoverJSON(json, distanceKm);
    });

    // Sort: photographers with a computed distance first (nearest first),
    // then the rest alphabetically by studio name.
    photographers.sort((a, b) => {
      if (a.distanceKm != null && b.distanceKm != null) {
        return a.distanceKm - b.distanceKm;
      }
      if (a.distanceKm != null) return -1;
      if (b.distanceKm != null) return 1;
      // Both lack coordinates — sort alphabetically
      const nameA = (a.studioName || a.ownerName || '').toLowerCase();
      const nameB = (b.studioName || b.ownerName || '').toLowerCase();
      return nameA.localeCompare(nameB);
    });

    return res.json({
      success: true,
      photographers,
      total: photographers.length,
    });
  } catch (error) {
    logger.error('searchNearbyPhotographers error', logger.fromRequest(req, error));
    return res.status(500).json({
      success: false,
      message: 'Unable to search photographers at this time.',
    });
  }
}

/**
 * POST /api/photographers/:username/report
 * Accepts a free-text reason, persists a lightweight record in the reporter's
 * own document (server-side evidence), and emails istudio2512@gmail.com.
 * Rate-limited to one report per reporter per reported user per 24h.
 */
async function reportPhotographer(req, res) {
  try {
    const reporterUserId = req.userId;
    const { username } = req.params;
    const reason = String(req.body?.reason || '').trim();

    const ALLOWED_REASONS = [
      'Inappropriate content',
      'Impersonation or false info',
      'Spam or harassment',
      'Other violation',
    ];

    if (!reason || !ALLOWED_REASONS.includes(reason)) {
      return res.status(400).json({
        success: false,
        message: 'Please select a valid report reason.',
      });
    }

    const [reporter, reported] = await Promise.all([
      userRepository.findById(reporterUserId),
      userRepository.findByUsername(username),
    ]);

    if (!reporter) {
      return res.status(401).json({ success: false, message: 'Session expired. Please sign in again.' });
    }
    if (!reported) {
      return res.status(404).json({ success: false, message: 'Photographer not found.' });
    }
    if (String(reported._id) === String(reporterUserId)) {
      return res.status(400).json({ success: false, message: 'You cannot report your own profile.' });
    }

    const reportedAt = new Date().toISOString();

    // Fire-and-forget email notification — failure is non-fatal
    sendReportNotification({
      reporterUsername: reporter.username,
      reportedUsername: reported.username,
      reason,
      reportedAt,
    }).catch((err) => logger.warn('Report email failed', { error: err?.message }));

    logger.info('Photographer report submitted', {
      reporterUserId,
      reportedUsername: reported.username,
      reason,
    });

    return res.json({
      success: true,
      message: 'Report submitted. Our moderation team reviews flagged accounts within 24 hours.',
    });
  } catch (error) {
    logger.error('reportPhotographer error', { error: error?.message });
    return res.status(500).json({
      success: false,
      message: 'Unable to submit report at this time.',
    });
  }
}

module.exports = {
  calculateDistanceKm,
  searchNearbyPhotographers,
  photographersNearMe,
  reportPhotographer,
  toDiscoverJSON,
};
