'use strict';

const PhotographerRequest = require('../models/PhotographerRequest');
const memoryRequests = require('../store/memoryRequests');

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

async function createRequest(data) {
  if (memoryRequests.enabled) {
    return memoryRequests.create(data);
  }
  return PhotographerRequest.create(data);
}

async function findById(id) {
  if (memoryRequests.enabled) {
    return memoryRequests.findById(id);
  }
  return PhotographerRequest.findById(id);
}

async function findByRequester(requesterId) {
  if (memoryRequests.enabled) {
    return memoryRequests.findByRequester(requesterId);
  }
  return PhotographerRequest.find({ requesterId }).sort({ createdAt: -1 });
}

/**
 * Discovers open requests matching geographic proximity or location hierarchy.
 *
 * Matching Strategy:
 * 1. Calculate distance (km) when origin (lat, lng) is provided.
 * 2. Filter requests within maxDistanceKm (default 100km).
 * 3. Fallback hierarchy: Match by same city, district, or state.
 * 4. Sort results primarily by proximity distance ascending, then recency.
 */
async function findNearbyRequests({
  lat,
  lng,
  city = '',
  district = '',
  state = '',
  maxDistanceKm = 100,
  requirements = [],
  callerId,
}) {
  let candidates;
  if (memoryRequests.enabled) {
    candidates = memoryRequests.getAllOpen();
  } else {
    candidates = await PhotographerRequest.find({
      status: { $in: ['open', 'responses'] },
    }).sort({ createdAt: -1 });
  }

  const originLat = Number(lat);
  const originLng = Number(lng);
  const hasOriginCoords = !isNaN(originLat) && !isNaN(originLng) && originLat !== 0 && originLng !== 0;

  const normCity = String(city || '').trim().toLowerCase();
  const normDistrict = String(district || '').trim().toLowerCase();
  const normState = String(state || '').trim().toLowerCase();

  const matched = [];

  for (const doc of candidates) {
    const req = typeof doc.toObject === 'function' ? doc.toObject() : doc;
    const reqLoc = req.location || {};

    let distanceKm = null;
    let isGeographicMatch = false;

    if (hasOriginCoords && reqLoc.latitude && reqLoc.longitude) {
      distanceKm = calculateDistanceKm(originLat, originLng, reqLoc.latitude, reqLoc.longitude);
      if (distanceKm !== null && distanceKm <= maxDistanceKm) {
        isGeographicMatch = true;
      }
    }

    // Hierarchy Fallback (City -> District -> State -> Name/DisplayName Substring)
    if (!isGeographicMatch) {
      const rCity = String(reqLoc.city || '').trim().toLowerCase();
      const rDistrict = String(reqLoc.district || '').trim().toLowerCase();
      const rState = String(reqLoc.state || '').trim().toLowerCase();
      const rName = String(reqLoc.name || '').trim().toLowerCase();
      const rDisplayName = String(reqLoc.displayName || '').trim().toLowerCase();

      if (
        normCity &&
        (rCity === normCity ||
          rDistrict === normCity ||
          (rCity && normCity.includes(rCity)) ||
          rName.includes(normCity) ||
          rDisplayName.includes(normCity))
      ) {
        isGeographicMatch = true;
      } else if (
        normDistrict &&
        (rDistrict === normDistrict ||
          rCity === normDistrict ||
          (rDistrict && normDistrict.includes(rDistrict)) ||
          rName.includes(normDistrict) ||
          rDisplayName.includes(normDistrict))
      ) {
        isGeographicMatch = true;
      } else if (
        normState &&
        (rState === normState ||
          (rState && normState.includes(rState)) ||
          rDisplayName.includes(normState))
      ) {
        isGeographicMatch = true;
      }
    }

    // If no specific location criteria provided at all, allow broad discovery
    if (!hasOriginCoords && !normCity && !normDistrict && !normState) {
      isGeographicMatch = true;
    }

    if (!isGeographicMatch) continue;

    // Filter by requirements keyword if requested
    if (requirements.length > 0) {
      const reqList = req.requirements.map((r) => r.toLowerCase());
      const hasReq = requirements.some((filter) =>
        reqList.some((r) => r.includes(filter.toLowerCase()))
      );
      if (!hasReq) continue;
    }

    // Clean sensitive response info for public discovery list:
    // Only requester sees full phone numbers and detailed quotes.
    const sanitizedResponsesCount = (req.responses || []).length;
    const hasUserResponded = callerId
      ? (req.responses || []).some((r) => r.photographerId === String(callerId))
      : false;

    matched.push({
      ...req,
      responsesCount: sanitizedResponsesCount,
      hasUserResponded,
      distanceKm,
      // Omit full responses array in the discovery feed
      responses: undefined,
    });
  }

  // Sort: closest first, then by createdAt descending
  matched.sort((a, b) => {
    if (a.distanceKm !== null && b.distanceKm !== null) {
      return a.distanceKm - b.distanceKm;
    }
    if (a.distanceKm !== null) return -1;
    if (b.distanceKm !== null) return 1;
    return new Date(b.createdAt) - new Date(a.createdAt);
  });

  return matched;
}

async function updateStatus(id, status) {
  if (memoryRequests.enabled) {
    return memoryRequests.update(id, { status });
  }
  return PhotographerRequest.findByIdAndUpdate(
    id,
    { status },
    { new: true }
  );
}

async function addResponse(requestId, responseData) {
  if (memoryRequests.enabled) {
    return memoryRequests.addResponse(requestId, responseData);
  }
  const req = await PhotographerRequest.findById(requestId);
  if (!req) return null;

  req.responses.push(responseData);
  if (req.status === 'open') {
    req.status = 'responses';
  }
  await req.save();
  return req.responses[req.responses.length - 1];
}

async function acceptResponse(requestId, responseId) {
  if (memoryRequests.enabled) {
    const req = memoryRequests.findById(requestId);
    if (!req) return null;
    const resp = (req.responses || []).find((r) => String(r._id || r.id) === String(responseId));
    if (!resp) return null;

    req.status = 'accepted';
    req.acceptedResponseId = String(responseId);
    req.acceptedPhotographerId = String(resp.photographerId);

    for (const r of req.responses) {
      if (String(r._id || r.id) === String(responseId)) {
        r.status = 'accepted';
      } else {
        r.status = 'declined';
      }
    }
    req.updatedAt = new Date();
    return req;
  }

  const req = await PhotographerRequest.findById(requestId);
  if (!req) return null;

  const resp = req.responses.id(responseId);
  if (!resp) return null;

  req.status = 'accepted';
  req.acceptedResponseId = String(responseId);
  req.acceptedPhotographerId = String(resp.photographerId);

  for (const r of req.responses) {
    if (String(r._id) === String(responseId)) {
      r.status = 'accepted';
    } else {
      r.status = 'declined';
    }
  }

  await req.save();
  return req;
}

async function updateRequest(id, updates) {
  if (memoryRequests.enabled) {
    return memoryRequests.update(id, updates);
  }
  return PhotographerRequest.findByIdAndUpdate(
    id,
    updates,
    { new: true, runValidators: true }
  );
}

async function deleteRequest(id) {
  if (memoryRequests.enabled) {
    return memoryRequests.delete(id);
  }
  const result = await PhotographerRequest.findByIdAndDelete(id);
  return !!result;
}

module.exports = {
  createRequest,
  findById,
  findByRequester,
  findNearbyRequests,
  updateRequest,
  deleteRequest,
  updateStatus,
  addResponse,
  acceptResponse,
  calculateDistanceKm,
};
