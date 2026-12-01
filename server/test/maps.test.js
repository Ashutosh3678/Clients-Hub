'use strict';

const assert = require('node:assert/strict');
const { describe, it, beforeEach, afterEach } = require('node:test');
const jwt = require('jsonwebtoken');
const request = require('supertest');

process.env.JWT_SECRET = 'test-secret-security-suite-32chars!!';
process.env.NODE_ENV = 'test';

const maps = require('../src/services/mapsService');
const { app } = require('../src/server');

const token = jwt.sign({ id: '64b000000000000000000001' }, process.env.JWT_SECRET, { algorithm: 'HS256', expiresIn: '1h' });
const KEY = 'AIzaTEST_KEY_1234567890';

/** Replaces global fetch; `routes` maps a URL substring to a JSON body. */
function stubFetch(routes, calls = []) {
  global.fetch = async (url, options = {}) => {
    const href = String(url);
    calls.push({ href, options });
    const match = Object.keys(routes).find((k) => href.includes(k));
    if (!match) return { ok: false, status: 404, json: async () => ({}) };
    const value = routes[match];
    const body = typeof value === 'function' ? value(href, options) : value;
    return { ok: true, status: 200, json: async () => body };
  };
  return calls;
}

const realFetch = global.fetch;

describe('mapsService with GOOGLE_MAPS_API_KEY', () => {
  beforeEach(() => {
    process.env.GOOGLE_MAPS_API_KEY = KEY;
    maps.clearCache();
  });
  afterEach(() => {
    global.fetch = realFetch;
    delete process.env.GOOGLE_MAPS_API_KEY;
  });

  it('maps Places autocomplete predictions and sends the key as a header', async () => {
    const calls = stubFetch({
      'places:autocomplete': {
        suggestions: [{
          placePrediction: {
            placeId: 'ChIJ_vintage_palace_123',
            text: { text: 'The Vintage Palace, Miyapur, Hyderabad' },
            structuredFormat: { mainText: { text: 'The Vintage Palace' }, secondaryText: { text: 'Miyapur, Hyderabad' } },
            distanceMeters: 4200,
          },
        }],
      },
    });
    const res = await maps.autocomplete('vintage palace', { sessionToken: 'sess_abcdefgh', lat: 17.49, lng: 78.35 });
    assert.equal(res.provider, 'google');
    assert.deepEqual(res.suggestions[0], {
      placeId: 'ChIJ_vintage_palace_123',
      primaryText: 'The Vintage Palace',
      secondaryText: 'Miyapur, Hyderabad',
      distanceMeters: 4200,
    });
    assert.equal(calls[0].options.headers['X-Goog-Api-Key'], KEY);
    const sent = JSON.parse(calls[0].options.body);
    assert.equal(sent.sessionToken, 'sess_abcdefgh');
    assert.deepEqual(sent.origin, { latitude: 17.49, longitude: 78.35 });
  });

  it('resolves place details into coordinates and Indian address parts', async () => {
    stubFetch({
      '/places/ChIJ_vintage_palace_123': {
        id: 'ChIJ_vintage_palace_123',
        displayName: { text: 'The Vintage Palace' },
        formattedAddress: 'Miyapur, Hyderabad, Telangana 500049, India',
        location: { latitude: 17.4965, longitude: 78.3563 },
        googleMapsUri: 'https://maps.google.com/?cid=1',
        addressComponents: [
          { longText: 'Hyderabad', shortText: 'Hyderabad', types: ['locality'] },
          { longText: 'Medchal–Malkajgiri District', shortText: 'Medchal', types: ['administrative_area_level_2'] },
          { longText: 'Telangana', shortText: 'TG', types: ['administrative_area_level_1'] },
          { longText: 'India', shortText: 'IN', types: ['country'] },
        ],
      },
    });
    const place = await maps.placeDetails('ChIJ_vintage_palace_123', { sessionToken: 'sess_abcdefgh' });
    assert.equal(place.latitude, 17.4965);
    assert.equal(place.city, 'Hyderabad');
    assert.equal(place.district, 'Medchal–Malkajgiri');
    assert.equal(place.state, 'Telangana');
    assert.equal(place.countryCode, 'in');
    assert.equal(place.provider, 'google');
  });

  it('geocodes via Places text search and caches the answer', async () => {
    const calls = stubFetch({
      'places:searchText': {
        places: [{
          id: 'ChIJ_x_1234567890',
          displayName: { text: 'Taj Falaknuma Palace' },
          formattedAddress: 'Engine Bowli, Falaknuma, Hyderabad',
          location: { latitude: 17.3313, longitude: 78.4675 },
          addressComponents: [{ longText: 'India', shortText: 'IN', types: ['country'] }],
        }],
      },
    });
    const a = await maps.geocode('Taj Falaknuma Palace');
    const b = await maps.geocode('taj falaknuma palace');
    assert.equal(a.name, 'Taj Falaknuma Palace');
    assert.equal(b.latitude, 17.3313);
    assert.equal(calls.length, 1, 'second lookup should come from cache');
  });

  it('falls back to the Geocoding API when text search finds nothing', async () => {
    stubFetch({
      'places:searchText': { places: [] },
      'geocode/json': {
        status: 'OK',
        results: [{
          place_id: 'abc',
          formatted_address: 'Plot 12, Madhapur, Hyderabad, Telangana, India',
          geometry: { location: { lat: 17.44, lng: 78.39 } },
          address_components: [{ long_name: 'Hyderabad', short_name: 'Hyderabad', types: ['locality'] }],
        }],
      },
    });
    const place = await maps.geocode('Plot 12 Madhapur');
    assert.equal(place.latitude, 17.44);
    assert.equal(place.city, 'Hyderabad');
  });

  it('reverse geocodes using the most precise result', async () => {
    stubFetch({
      'geocode/json': {
        status: 'OK',
        results: [
          { formatted_address: 'Telangana, India', types: ['administrative_area_level_1'], geometry: { location: { lat: 17, lng: 78 } }, address_components: [] },
          { formatted_address: '12 Road No 36, Jubilee Hills, Hyderabad', types: ['street_address'], geometry: { location: { lat: 17.43, lng: 78.40 } }, address_components: [] },
        ],
      },
    });
    const place = await maps.reverseGeocode(17.4301, 78.4012);
    assert.equal(place.formattedAddress, '12 Road No 36, Jubilee Hills, Hyderabad');
    assert.equal(place.latitude, 17.4301, 'keeps the exact coordinates that were asked for');
  });

  it('parses Routes API duration and distance', async () => {
    const calls = stubFetch({ computeRoutes: { routes: [{ distanceMeters: 18450, duration: '2310s' }] } });
    const r = await maps.route({ originLat: 17.44, originLng: 78.39, destLat: 17.33, destLng: 78.46 });
    assert.deepEqual(r, { distanceMeters: 18450, durationSeconds: 2310, mode: 'drive' });
    assert.equal(JSON.parse(calls[0].options.body).travelMode, 'DRIVE');
  });
});

describe('mapsService without a key (OpenStreetMap fallback)', () => {
  beforeEach(() => {
    delete process.env.GOOGLE_MAPS_API_KEY;
    maps.clearCache();
  });
  afterEach(() => { global.fetch = realFetch; });

  it('autocomplete returns ready-made places from Photon and never calls Google', async () => {
    const calls = stubFetch({
      'photon.komoot.io': {
        features: [{
          properties: { name: 'Charminar', city: 'Hyderabad', state: 'Telangana', country: 'India', countrycode: 'IN' },
          geometry: { coordinates: [78.4747, 17.3616] },
        }],
      },
    });
    const res = await maps.autocomplete('charminar');
    assert.equal(res.provider, 'osm');
    assert.equal(res.suggestions[0].place.latitude, 17.3616);
    assert.ok(calls.every((c) => !c.href.includes('googleapis')));
  });

  it('route returns null so the app uses straight-line distance', async () => {
    assert.equal(await maps.route({ originLat: 1, originLng: 1, destLat: 2, destLng: 2 }), null);
  });
});

describe('/api/maps routes', () => {
  afterEach(() => {
    global.fetch = realFetch;
    delete process.env.GOOGLE_MAPS_API_KEY;
    maps.clearCache();
  });

  it('require sign-in', async () => {
    const res = await request(app).get('/api/maps/autocomplete?q=palace');
    assert.equal(res.status, 401);
  });

  it('report the active provider without exposing the key', async () => {
    process.env.GOOGLE_MAPS_API_KEY = KEY;
    const res = await request(app).get('/api/maps/status').set('Authorization', `Bearer ${token}`);
    assert.equal(res.body.provider, 'google');
    assert.equal(JSON.stringify(res.body).includes(KEY), false);
  });

  it('turn a Google error into a friendly 5xx without leaking the key', async () => {
    process.env.GOOGLE_MAPS_API_KEY = KEY;
    global.fetch = async () => ({ ok: false, status: 403, json: async () => ({ error: { message: `API key ${KEY} not authorized` } }) });
    const res = await request(app).get('/api/maps/autocomplete?q=palace').set('Authorization', `Bearer ${token}`);
    assert.equal(res.status, 502);
    assert.equal(JSON.stringify(res.body).includes(KEY), false);
  });

  it('validate reverse geocode input', async () => {
    const res = await request(app).get('/api/maps/reverse?lat=abc').set('Authorization', `Bearer ${token}`);
    assert.equal(res.status, 400);
  });
});
