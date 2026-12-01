const maps = require('../services/mapsService');

const NOISE_PREFIXES = ['pillar', 'flat', 'plot', 'h.no', 'd.no', 'door', 'beside', 'opposite', 'near', 'room'];

async function lookup(query) {
  try {
    const place = await maps.geocode(query);
    return place ? { lat: place.latitude, lng: place.longitude } : null;
  } catch {
    return null;
  }
}

/**
 * Geocode a free-text address/venue/city to {lat, lng}.
 * Uses Google Maps when GOOGLE_MAPS_API_KEY is set, otherwise OpenStreetMap.
 * Long addresses with landmarks ("Pillar Number 102, The Vintage Palace, …")
 * are retried with the noisy parts removed. Returns null on failure — never throws.
 */
async function geocodeAddress(text) {
  if (!text || !text.trim()) return null;
  const clean = text.trim();

  let res = await lookup(clean);
  if (res) return res;

  const parts = clean.split(',').map((p) => p.trim()).filter(Boolean);
  if (parts.length > 1) {
    const meaningful = parts.filter((p) => !NOISE_PREFIXES.some((prefix) => p.toLowerCase().startsWith(prefix)));

    if (meaningful.length > 0 && meaningful.length !== parts.length) {
      res = await lookup(meaningful.join(', '));
      if (res) return res;
    }
    if (meaningful.length >= 3) {
      res = await lookup([meaningful[0], meaningful[meaningful.length - 2], meaningful[meaningful.length - 1]].join(', '));
      if (res) return res;
    }
    if (meaningful.length > 0) {
      res = await lookup(meaningful[0]);
      if (res) return res;
    }
  }

  return null;
}

module.exports = {
  geocodeAddress,
};
