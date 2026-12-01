const mongoose = require('mongoose');
const User = require('../models/User');
const memoryUsers = require('../store/memoryUsers');
const dataSecurity = require('../services/dataSecurity');
const fuzzySearch = require('../utils/fuzzySearch');

async function findByPhone(phone, { withPassword = false } = {}) {
  if (memoryUsers.enabled) {
    return memoryUsers.findByPhone(phone, withPassword);
  }

  // Phone is stored as plain text. We also fall back to the legacy
  // deterministic-encrypted form so that any old records still match.
  const rawPhone = String(phone).trim();
  const encryptedPhone = dataSecurity.encryptDeterministic(rawPhone);
  const query = User.findOne({
    $or: [{ phone: rawPhone }, { phone: encryptedPhone }],
  });
  if (withPassword) query.select('+password');
  return query;
}

async function findByUsername(username) {
  if (memoryUsers.enabled) {
    return memoryUsers.findByUsername(username);
  }

  return User.findOne({
    username: { $regex: new RegExp(`^${escapeRegex(username)}$`, 'i') },
  });
}

async function findById(id, { withPassword = false } = {}) {
  if (memoryUsers.enabled) {
    return memoryUsers.findById(id, withPassword);
  }
  const query = User.findById(id);
  if (withPassword) query.select('+password');
  return query;
}

async function findByGoogleId(googleId) {
  if (!googleId) return null;
  if (memoryUsers.enabled) {
    return memoryUsers.findByGoogleId(googleId);
  }
  return User.findOne({ googleId });
}

async function findByAppleId(appleId) {
  if (!appleId) return null;
  if (memoryUsers.enabled) {
    return memoryUsers.findByAppleId(appleId);
  }
  return User.findOne({ appleId });
}

async function findByEmail(email) {
  if (!email) return null;
  if (memoryUsers.enabled) {
    return memoryUsers.findByEmail(email);
  }
  const rawEmail = String(email).trim().toLowerCase();
  // Email is stored as plain text (case-insensitive lookup)
  return User.findOne({
    email: { $regex: new RegExp(`^${escapeRegex(rawEmail)}$`, 'i') },
  });
}

async function createUser(data) {
  const { username, phone = '', password = '', googleId = null, appleId = null, email = '', ownerName = '', logoUrl = '', address = '', isReviewAccount = false } = data;
  const cleanPhone = String(phone || '').trim();
  const cleanEmail = String(email || '').trim().toLowerCase();

  if (memoryUsers.enabled) {
    return memoryUsers.create({ username, phone: cleanPhone, password, googleId, appleId, email: cleanEmail, ownerName: ownerName || username, logoUrl, address, categories: data.categories || [], isReviewAccount });
  }
  return User.create({
    username,
    phone: cleanPhone || '',
    password: password || undefined,
    googleId: googleId || undefined,
    appleId: appleId || undefined,
    email: cleanEmail || '',
    ownerName: ownerName || username,
    logoUrl: logoUrl || '',
    address: address ? dataSecurity.encrypt(address) : '',
    categories: Array.isArray(data.categories) ? data.categories : [],
    isReviewAccount: isReviewAccount || false,
  });
}

async function updateUser(id, fields) {
  const secureFields = { ...fields };
  if (secureFields.phone !== undefined) {
    secureFields.phone = String(secureFields.phone || '').trim();
  }
  if (secureFields.email !== undefined) {
    secureFields.email = String(secureFields.email || '').trim().toLowerCase();
  }
  if (secureFields.address) {
    secureFields.address = dataSecurity.encrypt(secureFields.address);
  }
  if (secureFields.categories !== undefined) {
    secureFields.categories = Array.isArray(secureFields.categories)
      ? secureFields.categories
      : [];
  }

  if (memoryUsers.enabled) {
    return memoryUsers.update(id, fields);
  }
  return User.findByIdAndUpdate(id, { $set: secureFields }, { new: true });
}

function escapeRegex(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

async function deleteUserAccount(userId) {
  if (memoryUsers.enabled) {
    memoryUsers.remove(userId);
    const memoryInvoices = require('../store/memoryInvoices');
    const userInvoices = memoryInvoices.listByUser(userId);
    for (const inv of userInvoices) {
      memoryInvoices.remove(inv.id, userId);
    }
    return true;
  }

  const Client = require('../models/Client');
  const Event = require('../models/Event');
  const Payment = require('../models/Payment');
  const Expense = require('../models/Expense');
  const Deliverable = require('../models/Deliverable');
  const { Invoice } = require('../models/Invoice');
  const UserDevice = require('../models/UserDevice');
  const DeviceKeyBundle = require('../models/DeviceKeyBundle');
  const Conversation = require('../models/Conversation');
  const MessageEnvelope = require('../models/MessageEnvelope');

  // Chat data: the user's devices and keys, their direct conversations and
  // every ciphertext envelope in them. Sockets are disconnected first so a
  // deleted account cannot keep receiving relayed messages.
  try {
    require('../services/socketService').evictUser(String(userId), 'Account deleted');
  } catch (_) {}
  // Ratings: reviews by and about this user; re-rate everyone they reviewed.
  await require('../services/reviewService').deleteAllForUser(userId);

  const directConversations = await Conversation.find({ type: 'direct', participants: userId }).select('_id');
  const directIds = directConversations.map((c) => c._id);
  await Promise.all([
    UserDevice.deleteMany({ userId }),
    DeviceKeyBundle.deleteMany({ userId }),
    MessageEnvelope.deleteMany({
      $or: [
        { conversationId: { $in: directIds } },
        { senderUserId: userId },
        { recipientUserId: userId },
      ],
    }),
    Conversation.deleteMany({ _id: { $in: directIds } }),
    Conversation.updateMany({ type: 'group', participants: userId }, { $pull: { participants: userId } }),
  ]);

  await Promise.all([
    Client.deleteMany({ userId }),
    Event.deleteMany({ userId }),
    Payment.deleteMany({ userId }),
    Expense.deleteMany({ userId }),
    Deliverable.deleteMany({ userId }),
    Invoice.deleteMany({ userId }),
    User.deleteOne({ _id: userId }),
  ]);
  return true;
}

/**
 * Search for photographer profiles matching a free-text query.
 *
 * Strategy:
 *   1. Build a MongoDB candidate query on NON-encrypted plain-text fields
 *      (city, district, state, studioName, ownerName, username, specialties,
 *       about, categories).  The `address` field is AES-256-GCM encrypted with
 *       a random IV — plaintext regex against ciphertext never matches and is
 *       intentionally excluded here.
 *   2. Include per-token typo-tolerant patterns for tokens ≥ 3 chars.
 *   3. Include category synonym expansion (e.g. "wedding" → Traditional Photographer).
 *   4. Fallback: if the primary query returns 0 candidates, broaden to all
 *      users matching any active pre-filters so extreme typos are still caught.
 *   5. Always run JS fuzzy scoring on every candidate; sort by score descending.
 *      The JS scorer decrypts `address` in-memory (Mongoose post-init) and
 *      includes it in scoring so address-only profiles are still ranked.
 */
async function searchPhotographers({ userId, location, query, state, district, category, categories, limit = 50, includeSelf = false }) {
  if (memoryUsers.enabled) {
    return memoryUsers.searchPhotographers({ userId, location, query, state, district, category, categories, limit, includeSelf });
  }

  const mongoose = require('mongoose');
  const baseFilter = { isReviewAccount: { $ne: true } };
  if (!includeSelf && userId && mongoose.Types.ObjectId.isValid(userId)) {
    baseFilter._id = { $ne: userId };
  }

  // ── Structured pre-filters (state / district / explicit categories) ────────
  const baseConditions = [];
  const normalizedState    = String(state    || '').trim();
  const normalizedDistrict = String(district || '').trim();

  if (normalizedState) {
    baseConditions.push({ state: { $regex: escapeRegex(normalizedState), $options: 'i' } });
  }
  if (normalizedDistrict) {
    baseConditions.push({
      $or: [
        { district: { $regex: escapeRegex(normalizedDistrict), $options: 'i' } },
        { district: { $in: ['', null] }, city: { $regex: escapeRegex(normalizedDistrict), $options: 'i' } },
      ],
    });
  }

  const catList = Array.isArray(categories) && categories.length > 0
    ? categories.map((c) => String(c).trim()).filter(Boolean)
    : (category && String(category).trim() ? [String(category).trim()] : []);

  if (catList.length > 0) {
    const catConditions = catList.map((catItem) => {
      const escapedCat = escapeRegex(catItem);
      return {
        $or: [
          { categories: { $elemMatch: { $regex: escapedCat, $options: 'i' } } },
          { specialties: { $regex: escapedCat, $options: 'i' } },
        ],
      };
    });
    baseConditions.push({ $or: catConditions });
  }

  const loc = String(location || query || '').trim();

  // ── No free-text query — apply base filters only ──────────────────────────
  if (!loc) {
    const filter = { ...baseFilter };
    if (baseConditions.length > 0) filter.$and = baseConditions;
    return User.find(filter).limit(Number(limit) || 50);
  }

  // ── Candidate retrieval — plain-text fields only ──────────────────────────
  const normLoc     = fuzzySearch.normalizeText(loc);
  const escapedLoc  = escapeRegex(loc);
  const squashedLoc = escapeRegex(fuzzySearch.squashText(loc));

  // Only tokens ≥ 3 chars generate per-token regex clauses
  const meaningfulTokens  = normLoc.split(' ').filter((t) => t.length >= 3);
  const relatedCategories = fuzzySearch.getRelatedCategoriesForQuery(loc);

  // All plain-text fields to run the full-phrase query against
  const TEXT_FIELDS     = ['city', 'studioName', 'ownerName', 'state', 'district', 'username', 'specialties', 'about'];
  // Subset used for per-token / squash / alias clauses (highest signal fields)
  const LOCATION_FIELDS = ['city', 'studioName', 'district', 'ownerName', 'username'];

  const locOrClauses = [
    // Full-phrase match on all text fields (no `address` — encrypted)
    ...TEXT_FIELDS.map((f) => ({ [f]: { $regex: escapedLoc, $options: 'i' } })),
    { categories: { $elemMatch: { $regex: escapedLoc, $options: 'i' } } },
  ];

  // Squashed phrase variant (e.g. "thilaknagar" → matches "thilak nagar")
  if (squashedLoc && squashedLoc !== escapedLoc) {
    LOCATION_FIELDS.forEach((f) => {
      locOrClauses.push({ [f]: { $regex: squashedLoc, $options: 'i' } });
    });
  }

  // Per-token with typo patterns
  for (const token of meaningfulTokens) {
    const escapedToken = escapeRegex(token);
    const typoPattern  = fuzzySearch.buildTypoRegex(token);

    LOCATION_FIELDS.forEach((f) => {
      locOrClauses.push({ [f]: { $regex: escapedToken, $options: 'i' } });
      if (typoPattern !== escapedToken) {
        locOrClauses.push({ [f]: { $regex: typoPattern, $options: 'i' } });
      }
    });

    // City alias expansion
    const alias = fuzzySearch.CITY_ALIASES[token.toLowerCase()];
    if (alias) {
      const escapedAlias = escapeRegex(alias);
      ['city', 'district'].forEach((f) => {
        locOrClauses.push({ [f]: { $regex: escapedAlias, $options: 'i' } });
      });
    }
  }

  // Category synonym expansion
  for (const relCat of relatedCategories) {
    const escapedRel = escapeRegex(relCat);
    locOrClauses.push(
      { categories: { $elemMatch: { $regex: escapedRel, $options: 'i' } } },
      { specialties: { $regex: escapedRel, $options: 'i' } },
    );
  }

  const candidateFetchLimit = Math.max(Number(limit) * 4, 150);
  const candidateFilter = { ...baseFilter, $and: [...baseConditions, { $or: locOrClauses }] };

  let candidates = await User.find(candidateFilter).limit(candidateFetchLimit);

  // ── Fallback: broaden scope for extreme typos or address-only profiles ────
  if (candidates.length === 0) {
    const fallbackFilter = { ...baseFilter };
    if (baseConditions.length > 0) fallbackFilter.$and = baseConditions;
    candidates = await User.find(fallbackFilter).limit(Math.max(candidateFetchLimit, 200));
  }

  // ── JS fuzzy scoring — always run on every candidate ─────────────────────
  // The scorer decrypts `address` in-memory and uses it for scoring, so
  // users whose only location info is in the encrypted address are still found.
  const scored = [];
  for (const doc of candidates) {
    const score = fuzzySearch.scorePhotographerMatch(doc, loc);
    if (score > 0) scored.push({ doc, score });
  }

  scored.sort((a, b) => b.score - a.score);
  return scored.slice(0, Number(limit) || 50).map((item) => item.doc);
}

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
 * Finds all active photographers located in or near the requested location.
 */
async function findNearbyPhotographersForRequest({
  excludeUserId,
  latitude,
  longitude,
  city = '',
  district = '',
  state = '',
  name = '',
  displayName = '',
  maxDistanceKm = 100,
}) {
  if (memoryUsers.enabled) {
    return memoryUsers.findNearbyPhotographersForRequest
      ? memoryUsers.findNearbyPhotographersForRequest({
          excludeUserId,
          city,
          district,
          name,
          displayName,
        })
      : [];
  }

  const originLat = Number(latitude);
  const originLng = Number(longitude);
  const hasOriginCoords =
    !isNaN(originLat) && !isNaN(originLng) && originLat !== 0 && originLng !== 0;

  const normCity = String(city || '').trim().toLowerCase();
  const normDistrict = String(district || '').trim().toLowerCase();
  const normState = String(state || '').trim().toLowerCase();
  const normName = String(name || '').trim().toLowerCase();
  const normDisplayName = String(displayName || '').trim().toLowerCase();

  const locationTokens = `${normCity} ${normDistrict} ${normName} ${normDisplayName}`
    .split(/[\s,]+/)
    .map((t) => t.trim())
    .filter((t) => t.length >= 3);

  const baseFilter = {
    isReviewAccount: { $ne: true },
  };
  if (excludeUserId) {
    baseFilter._id = { $ne: excludeUserId };
  }

  const candidates = await User.find(baseFilter).select(
    'username studioName ownerName city district state latitude longitude',
  );

  const matched = [];

  for (const user of candidates) {
    let isMatch = false;

    // 1. Proximity check if both coordinates exist
    if (hasOriginCoords && user.latitude && user.longitude) {
      const dist = calculateDistanceKm(originLat, originLng, user.latitude, user.longitude);
      if (dist !== null && dist <= maxDistanceKm) {
        isMatch = true;
      }
    }

    // 2. City / District / State hierarchy matching
    if (!isMatch) {
      const uCity = String(user.city || '').trim().toLowerCase();
      const uDistrict = String(user.district || '').trim().toLowerCase();
      const uState = String(user.state || '').trim().toLowerCase();

      if (
        uCity &&
        (uCity === normCity ||
          normName.includes(uCity) ||
          normDisplayName.includes(uCity) ||
          (normCity && uCity.includes(normCity)) ||
          locationTokens.some((tok) => uCity.includes(tok) || tok.includes(uCity)))
      ) {
        isMatch = true;
      } else if (
        uDistrict &&
        (uDistrict === normDistrict ||
          normName.includes(uDistrict) ||
          normDisplayName.includes(uDistrict) ||
          (normDistrict && uDistrict.includes(normDistrict)) ||
          locationTokens.some((tok) => uDistrict.includes(tok) || tok.includes(uDistrict)))
      ) {
        isMatch = true;
      } else if (uState && normState && uState === normState) {
        if (!normCity && !normDistrict) {
          isMatch = true;
        }
      }
    }

    if (isMatch) {
      matched.push({
        id: user._id.toString(),
        username: user.username,
        studioName: user.studioName || user.ownerName || user.username,
        city: user.city || '',
      });
    }
  }

  return matched;
}

/**
 * Photographers nearest to a point, closest first.
 *
 * Searches outward in rings (25 → 50 → 100 → 250 km) with a latitude/longitude
 * bounding-box query (index-backed), then measures exact distances, so the
 * nearest photographers are found no matter how many exist in total.
 * Returns { users: [{ doc, distanceKm }], radiusKm } where radiusKm is the
 * ring that produced the results.
 */
const NEAR_ME_RADII_KM = [25, 50, 100, 250];

async function findPhotographersNear({ userId, latitude, longitude, limit = 20 }) {
  const lat = Number(latitude);
  const lng = Number(longitude);
  const max = Math.min(Math.max(Number(limit) || 20, 1), 50);
  if (!Number.isFinite(lat) || !Number.isFinite(lng) || (lat === 0 && lng === 0)) {
    return { users: [], radiusKm: 0 };
  }

  const withDistance = (docs) => docs
    .map((doc) => ({ doc, distanceKm: calculateDistanceKm(lat, lng, doc.latitude, doc.longitude) }))
    .filter((r) => r.distanceKm !== null)
    .sort((a, b) => a.distanceKm - b.distanceKm);

  if (memoryUsers.enabled) {
    const all = memoryUsers.searchPhotographers({ userId, limit: 1000 }) || [];
    for (const radiusKm of NEAR_ME_RADII_KM) {
      const hits = withDistance(all).filter((r) => r.distanceKm <= radiusKm);
      if (hits.length >= max || radiusKm === NEAR_ME_RADII_KM[NEAR_ME_RADII_KM.length - 1]) {
        return { users: hits.slice(0, max), radiusKm };
      }
    }
  }

  let hits = [];
  let usedRadius = NEAR_ME_RADII_KM[0];
  for (const radiusKm of NEAR_ME_RADII_KM) {
    usedRadius = radiusKm;
    const dLat = radiusKm / 111.32;
    const cosLat = Math.max(Math.cos((lat * Math.PI) / 180), 0.01);
    const dLng = radiusKm / (111.32 * cosLat);
    const filter = {
      isReviewAccount: { $ne: true },
      latitude: { $gte: lat - dLat, $lte: lat + dLat },
      longitude: { $gte: lng - dLng, $lte: lng + dLng },
    };
    if (userId && mongoose.Types.ObjectId.isValid(String(userId))) {
      filter._id = { $ne: new mongoose.Types.ObjectId(String(userId)) };
    }
    // The box is larger than the circle; trim to the true radius.
    const docs = await User.find(filter).limit(500);
    hits = withDistance(docs).filter((r) => r.distanceKm <= radiusKm);
    if (hits.length >= max) break;
  }
  return { users: hits.slice(0, max), radiusKm: usedRadius };
}

module.exports = {
  findPhotographersNear,
  findByPhone,
  findByUsername,
  findByGoogleId,
  findByAppleId,
  findByEmail,
  findById,
  createUser,
  updateUser,
  deleteUserAccount,
  searchPhotographers,
  findNearbyPhotographersForRequest,
};
