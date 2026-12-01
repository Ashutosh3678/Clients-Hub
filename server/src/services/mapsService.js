'use strict';

/**
 * Server-side Google Maps Platform access.
 *
 * The API key never leaves the server: the app calls /api/maps/* and this
 * module talks to Google. When GOOGLE_MAPS_API_KEY is not set, every function
 * falls back to the free OpenStreetMap services the app used before
 * (Photon + Nominatim), so local development keeps working without a key.
 *
 * Google APIs used (enable these on the key's Cloud project):
 *   - Places API (New)  — autocomplete + place details
 *   - Geocoding API     — address <-> coordinates
 *   - Routes API        — drive time / distance
 */

const logger = require('../config/logger');

const PLACES_BASE = 'https://places.googleapis.com/v1';
const GEOCODE_URL = 'https://maps.googleapis.com/maps/api/geocode/json';
const ROUTES_URL = 'https://routes.googleapis.com/directions/v2:computeRoutes';
const PHOTON_URL = process.env.PHOTON_API_URL || 'https://photon.komoot.io/api';
const NOMINATIM_URL = 'https://nominatim.openstreetmap.org';
const TIMEOUT_MS = 6000;
const OSM_HEADERS = { 'User-Agent': 'ClientsHubStudio/1.0' };

function apiKey() {
  const key = String(process.env.GOOGLE_MAPS_API_KEY || '').trim();
  return key && !key.includes('replace_with') ? key : '';
}

function isGoogleConfigured() {
  return Boolean(apiKey());
}

// ── Small TTL cache (saves quota on repeated geocodes of the same venue) ──
const CACHE_MAX = 1000;
const CACHE_TTL_MS = 24 * 60 * 60 * 1000;
const cache = new Map();

async function cached(key, loader) {
  const hit = cache.get(key);
  if (hit && hit.expires > Date.now()) return hit.value;
  const value = await loader();
  if (value !== null && value !== undefined) {
    if (cache.size >= CACHE_MAX) cache.delete(cache.keys().next().value);
    cache.set(key, { value, expires: Date.now() + CACHE_TTL_MS });
  }
  return value;
}

function clearCache() {
  cache.clear();
}

async function fetchJson(url, options = {}) {
  const response = await fetch(url, { ...options, signal: AbortSignal.timeout(TIMEOUT_MS) });
  const body = await response.json().catch(() => null);
  if (!response.ok) {
    const message = body?.error?.message || body?.error_message || `HTTP ${response.status}`;
    const error = new Error(message);
    error.status = response.status;
    throw error;
  }
  return body;
}

function validCoord(lat, lng) {
  return Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180;
}

function cleanDistrict(value, countryCode) {
  if (!value) return null;
  return String(countryCode || '').toLowerCase() === 'in'
    ? value.replace(/\s+(district|mandal|division|zone)$/i, '').trim()
    : value;
}

/**
 * Turns Google address components into the app's place shape.
 * Works for both Geocoding (long_name/short_name) and Places (longText/shortText).
 */
function fromGoogleComponents(components = []) {
  const find = (type) => components.find((c) => (c.types || []).includes(type));
  const long = (type) => {
    const c = find(type);
    return c ? (c.long_name || c.longText || null) : null;
  };
  const short = (type) => {
    const c = find(type);
    return c ? (c.short_name || c.shortText || null) : null;
  };
  const countryCode = (short('country') || '').toLowerCase() || null;
  return {
    city: long('locality') || long('postal_town') || long('administrative_area_level_3')
      || long('sublocality') || long('administrative_area_level_2'),
    district: cleanDistrict(long('administrative_area_level_2') || long('administrative_area_level_3'), countryCode),
    state: long('administrative_area_level_1'),
    country: long('country'),
    countryCode,
  };
}

// ── Autocomplete ──────────────────────────────────────────────────────────

/**
 * @returns {Promise<{provider:string, suggestions:Array}>}
 * Each suggestion: { placeId, primaryText, secondaryText, distanceMeters?, place? }.
 * Google suggestions carry no coordinates (call placeDetails on select);
 * OSM fallback suggestions include a full `place`.
 */
async function autocomplete(input, { sessionToken, lat, lng } = {}) {
  const query = String(input || '').trim();
  if (query.length < 2) return { provider: isGoogleConfigured() ? 'google' : 'osm', suggestions: [] };

  if (isGoogleConfigured()) {
    const body = { input: query, languageCode: 'en' };
    if (sessionToken) body.sessionToken = sessionToken;
    if (validCoord(lat, lng)) {
      body.origin = { latitude: lat, longitude: lng };
      body.locationBias = { circle: { center: { latitude: lat, longitude: lng }, radius: 50000 } };
    }
    const data = await fetchJson(`${PLACES_BASE}/places:autocomplete`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Goog-Api-Key': apiKey() },
      body: JSON.stringify(body),
    });
    const suggestions = (data?.suggestions || [])
      .map((s) => s.placePrediction)
      .filter(Boolean)
      .map((p) => ({
        placeId: p.placeId,
        primaryText: p.structuredFormat?.mainText?.text || p.text?.text || '',
        secondaryText: p.structuredFormat?.secondaryText?.text || '',
        distanceMeters: Number.isFinite(p.distanceMeters) ? p.distanceMeters : null,
      }));
    return { provider: 'google', suggestions };
  }

  const places = await photonSearch(query, { lat, lng, limit: 6 });
  return {
    provider: 'osm',
    suggestions: places.map((place) => ({
      placeId: null,
      primaryText: place.name,
      secondaryText: place.formattedAddress,
      distanceMeters: null,
      place,
    })),
  };
}

// ── Place details ─────────────────────────────────────────────────────────

async function placeDetails(placeId, { sessionToken } = {}) {
  if (!isGoogleConfigured()) return null;
  const id = String(placeId || '').trim();
  if (!/^[A-Za-z0-9_-]{10,300}$/.test(id)) return null;

  return cached(`details:${id}`, async () => {
    const url = new URL(`${PLACES_BASE}/places/${encodeURIComponent(id)}`);
    if (sessionToken) url.searchParams.set('sessionToken', sessionToken);
    const p = await fetchJson(url, {
      headers: {
        'X-Goog-Api-Key': apiKey(),
        'X-Goog-FieldMask': 'id,displayName,formattedAddress,location,addressComponents,googleMapsUri',
      },
    });
    const lat = p?.location?.latitude;
    const lng = p?.location?.longitude;
    if (!validCoord(lat, lng)) return null;
    return {
      placeId: p.id,
      name: p.displayName?.text || p.formattedAddress || '',
      formattedAddress: p.formattedAddress || '',
      latitude: lat,
      longitude: lng,
      googleMapsUri: p.googleMapsUri || null,
      ...fromGoogleComponents(p.addressComponents),
      provider: 'google',
    };
  });
}

// ── Geocoding ─────────────────────────────────────────────────────────────

function fromGeocodeResult(r) {
  const lat = r?.geometry?.location?.lat;
  const lng = r?.geometry?.location?.lng;
  if (!validCoord(lat, lng)) return null;
  const formatted = r.formatted_address || '';
  return {
    placeId: r.place_id || null,
    name: formatted.split(',')[0].trim() || formatted,
    formattedAddress: formatted,
    latitude: lat,
    longitude: lng,
    ...fromGoogleComponents(r.address_components),
    provider: 'google',
  };
}

/** Free-text address/venue -> best place, or null. */
async function geocode(address, { lat, lng } = {}) {
  const query = String(address || '').trim();
  if (!query) return null;

  if (isGoogleConfigured()) {
    return cached(`geocode:${query.toLowerCase()}`, async () => {
      // Venues ("The Vintage Palace, Miyapur") resolve best via Places text
      // search; plain addresses via the Geocoding API. Try Places first.
      try {
        const body = { textQuery: query, languageCode: 'en', pageSize: 1 };
        if (validCoord(lat, lng)) {
          body.locationBias = { circle: { center: { latitude: lat, longitude: lng }, radius: 50000 } };
        }
        const data = await fetchJson(`${PLACES_BASE}/places:searchText`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'X-Goog-Api-Key': apiKey(),
            'X-Goog-FieldMask': 'places.id,places.displayName,places.formattedAddress,places.location,places.addressComponents,places.googleMapsUri',
          },
          body: JSON.stringify(body),
        });
        const p = data?.places?.[0];
        if (p && validCoord(p.location?.latitude, p.location?.longitude)) {
          return {
            placeId: p.id,
            name: p.displayName?.text || p.formattedAddress || query,
            formattedAddress: p.formattedAddress || '',
            latitude: p.location.latitude,
            longitude: p.location.longitude,
            googleMapsUri: p.googleMapsUri || null,
            ...fromGoogleComponents(p.addressComponents),
            provider: 'google',
          };
        }
      } catch (error) {
        logger.warn('Places text search failed; trying Geocoding API', { error: error.message });
      }

      const url = new URL(GEOCODE_URL);
      url.searchParams.set('address', query);
      url.searchParams.set('key', apiKey());
      const data = await fetchJson(url);
      if (data?.status !== 'OK') return null;
      return fromGeocodeResult(data.results[0]);
    });
  }

  const places = await photonSearch(query, { lat, lng, limit: 1 });
  return places[0] || null;
}

/** Coordinates -> address details, or null. */
async function reverseGeocode(lat, lng) {
  if (!validCoord(lat, lng)) return null;
  const key = `reverse:${lat.toFixed(5)},${lng.toFixed(5)}`;

  if (isGoogleConfigured()) {
    return cached(key, async () => {
      const url = new URL(GEOCODE_URL);
      url.searchParams.set('latlng', `${lat},${lng}`);
      url.searchParams.set('key', apiKey());
      const data = await fetchJson(url);
      if (data?.status !== 'OK' || !data.results?.length) return null;
      // Prefer a precise result (street address / premise / POI) for the name.
      const precise = data.results.find((r) => (r.types || []).some((t) =>
        ['street_address', 'premise', 'point_of_interest', 'establishment', 'route'].includes(t)))
        || data.results[0];
      const place = fromGeocodeResult(precise);
      return place ? { ...place, latitude: lat, longitude: lng } : null;
    });
  }

  return cached(`osm-${key}`, () => nominatimReverse(lat, lng));
}

// ── Routes (drive time / distance) ────────────────────────────────────────

const TRAVEL_MODES = { drive: 'DRIVE', walk: 'WALK', bicycle: 'BICYCLE', transit: 'TRANSIT', two_wheeler: 'TWO_WHEELER' };

/**
 * @returns {Promise<{distanceMeters:number, durationSeconds:number, mode:string}|null>}
 * Null when Google is not configured (the app falls back to straight-line distance).
 */
async function route({ originLat, originLng, destLat, destLng, mode = 'drive' }) {
  if (!isGoogleConfigured()) return null;
  if (!validCoord(originLat, originLng) || !validCoord(destLat, destLng)) return null;
  const travelMode = TRAVEL_MODES[mode] || 'DRIVE';

  const body = {
    origin: { location: { latLng: { latitude: originLat, longitude: originLng } } },
    destination: { location: { latLng: { latitude: destLat, longitude: destLng } } },
    travelMode,
  };
  if (travelMode === 'DRIVE' || travelMode === 'TWO_WHEELER') body.routingPreference = 'TRAFFIC_AWARE';

  const data = await fetchJson(ROUTES_URL, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-Goog-Api-Key': apiKey(),
      'X-Goog-FieldMask': 'routes.distanceMeters,routes.duration',
    },
    body: JSON.stringify(body),
  });
  const r = data?.routes?.[0];
  if (!r) return null;
  const seconds = Number(String(r.duration || '0s').replace('s', ''));
  return {
    distanceMeters: Number(r.distanceMeters) || 0,
    durationSeconds: Number.isFinite(seconds) ? Math.round(seconds) : 0,
    mode,
  };
}

// ── OpenStreetMap fallbacks (no key) ──────────────────────────────────────

async function photonSearch(query, { lat, lng, limit = 6 } = {}) {
  try {
    const url = new URL(`${PHOTON_URL}/`);
    url.searchParams.set('q', query);
    url.searchParams.set('limit', String(limit));
    if (validCoord(lat, lng)) {
      url.searchParams.set('lat', String(lat));
      url.searchParams.set('lon', String(lng));
    }
    const data = await fetchJson(url, { headers: OSM_HEADERS });
    return (data?.features || []).map((f) => {
      const [lon, la] = f.geometry?.coordinates || [];
      const p = f.properties || {};
      if (!validCoord(la, lon)) return null;
      const name = p.name || p.street || p.city || query;
      const formattedAddress = [p.name, p.street, p.locality || p.district, p.city, p.state, p.country]
        .filter((x, i, arr) => x && arr.indexOf(x) === i).join(', ');
      const countryCode = (p.countrycode || '').toLowerCase() || null;
      return {
        placeId: null,
        name,
        formattedAddress: formattedAddress || name,
        latitude: la,
        longitude: lon,
        city: p.city || p.county || null,
        district: cleanDistrict(p.district || p.county || null, countryCode),
        state: p.state || null,
        country: p.country || null,
        countryCode,
        provider: 'osm',
      };
    }).filter(Boolean);
  } catch (error) {
    logger.warn('Photon search failed', { error: error.message });
    return [];
  }
}

async function nominatimReverse(lat, lng) {
  try {
    const url = new URL(`${NOMINATIM_URL}/reverse`);
    url.searchParams.set('format', 'json');
    url.searchParams.set('lat', String(lat));
    url.searchParams.set('lon', String(lng));
    url.searchParams.set('zoom', '18');
    url.searchParams.set('addressdetails', '1');
    const data = await fetchJson(url, { headers: OSM_HEADERS });
    if (!data || data.error) return null;
    const a = data.address || {};
    const countryCode = (a.country_code || '').toLowerCase() || null;
    const formatted = String(data.display_name || '').split(',').slice(0, 3).map((s) => s.trim()).join(', ');
    return {
      placeId: null,
      name: data.name || formatted.split(',')[0] || '',
      formattedAddress: formatted,
      latitude: lat,
      longitude: lng,
      city: a.city || a.town || a.village || a.municipality || a.suburb || null,
      district: cleanDistrict(a.state_district || a.district || a.county || null, countryCode),
      state: a.state || a.province || a.region || null,
      country: a.country || null,
      countryCode,
      provider: 'osm',
    };
  } catch (error) {
    logger.warn('Nominatim reverse failed', { error: error.message });
    return null;
  }
}

module.exports = {
  isGoogleConfigured,
  autocomplete,
  placeDetails,
  geocode,
  reverseGeocode,
  route,
  clearCache,
  // exported for tests
  _fromGoogleComponents: fromGoogleComponents,
};
