'use strict';

/**
 * "Photographers near me" and the mandatory, Google-verified studio location.
 * Runs on the in-memory user store (no database needed).
 */

const assert = require('node:assert/strict');
const { describe, it, before, after } = require('node:test');
const jwt = require('jsonwebtoken');
const request = require('supertest');

process.env.JWT_SECRET = 'test-secret-security-suite-32chars!!';
process.env.NODE_ENV = 'test';
delete process.env.GOOGLE_MAPS_API_KEY;

const memoryUsers = require('../src/store/memoryUsers');
memoryUsers.enabled = true;

const { app } = require('../src/server');

const sign = (id) => jwt.sign({ id: String(id) }, process.env.JWT_SECRET, { algorithm: 'HS256', expiresIn: '1h' });

// An empty spot in the South Pacific (so no real dev data is nearby) and
// points due south of it at known distances (1° latitude ≈ 111.2 km).
const HOME = { latitude: -45.0, longitude: -120.0 };
const south = (km) => ({ latitude: -45.0 - km / 111.2, longitude: -120.0 });

// The memory store also writes users to a local dev file; remove ours after.
const created = [];
after(() => created.forEach((id) => memoryUsers.remove(id)));

async function makeUser(username, extra = {}) {
  const doc = memoryUsers.create({
    username: `${username}_${Date.now() % 100000}`,
    phone: String(9000000000 + Math.floor(Math.random() * 99999999)),
    password: 'x'.repeat(60),
    studioName: `${username} studio`,
    ...extra,
  });
  created.push(doc._id);
  return { id: doc._id, username: doc.username, short: username };
}

describe('GET /api/photographers/near-me', () => {
  let me;
  let noLocation;

  before(async () => {
    me = await makeUser('nm_me', HOME);
    noLocation = await makeUser('nm_nolocation');
    await makeUser('nm_secunderabad', south(3.9));
    await makeUser('nm_gachibowli', south(12));
    await makeUser('nm_warangal', south(133));
    await makeUser('nm_mumbai', south(620));
  });

  it('lists nearby photographers nearest first, with distances, excluding me', async () => {
    const res = await request(app).get('/api/photographers/near-me').set('Authorization', `Bearer ${sign(me.id)}`);
    assert.equal(res.status, 200);
    const names = res.body.photographers.map((p) => p.studioName);
    assert.deepEqual(names.slice(0, 2), ['nm_secunderabad studio', 'nm_gachibowli studio']);
    assert.ok(!names.includes('nm_me studio'), 'never lists the caller');
    assert.ok(!names.includes('nm_nolocation studio'), 'skips photographers without a location');
    assert.ok(!names.includes('nm_mumbai studio'), 'stays within the 250 km search limit');
    assert.ok(res.body.photographers[0].distanceKm > 3 && res.body.photographers[0].distanceKm < 5);
    const d = res.body.photographers.map((p) => p.distanceKm);
    assert.deepEqual(d, [...d].sort((a, b) => a - b));
  });

  it('widens the search radius until it finds enough photographers', async () => {
    const res = await request(app).get('/api/photographers/near-me?limit=3').set('Authorization', `Bearer ${sign(me.id)}`);
    assert.equal(res.body.radiusKm, 250);
    assert.deepEqual(
      res.body.photographers.map((p) => p.studioName),
      ['nm_secunderabad studio', 'nm_gachibowli studio', 'nm_warangal studio'],
    );

    const close = await request(app).get('/api/photographers/near-me?limit=2').set('Authorization', `Bearer ${sign(me.id)}`);
    assert.equal(close.body.radiusKm, 25);
  });

  it('keeps private fields out of the payload', async () => {
    const res = await request(app).get('/api/photographers/near-me').set('Authorization', `Bearer ${sign(me.id)}`);
    for (const p of res.body.photographers) {
      assert.equal(p.googleId, undefined);
      assert.equal(p.appleId, undefined);
      assert.equal(p.paymentQrUrl, undefined);
    }
  });

  it('asks for a studio location first', async () => {
    const res = await request(app).get('/api/photographers/near-me').set('Authorization', `Bearer ${sign(noLocation.id)}`);
    assert.equal(res.status, 409);
    assert.equal(res.body.code, 'LOCATION_REQUIRED');
  });

  it('requires sign-in', async () => {
    assert.equal((await request(app).get('/api/photographers/near-me')).status, 401);
  });
});

describe('studio location on profile save', () => {
  let user;
  const as = () => ({ Authorization: `Bearer ${sign(user.id)}` });

  before(async () => {
    user = await makeUser('loc_legacy', { latitude: 17.4, longitude: 78.4, address: 'Old typed address' });
  });

  it('legacy users (location never picked on Google Maps) are flagged', async () => {
    const res = await request(app).get('/api/auth/me').set(as());
    assert.equal(res.body.user.locationVerified, false);
  });

  it('picking the studio on Google Maps marks the location verified', async () => {
    const res = await request(app).patch('/api/auth/profile').set(as()).send({
      address: 'The Vintage Palace, Miyapur, Hyderabad',
      latitude: 17.4965,
      longitude: 78.3563,
      locationVerified: true,
      locationPlaceId: 'ChIJ_vintage_palace_123',
    });
    assert.equal(res.status, 200, JSON.stringify(res.body));
    assert.equal(res.body.user.locationVerified, true);
    assert.equal(res.body.user.latitude, 17.4965);
  });

  it('other profile edits keep the verification', async () => {
    const res = await request(app).patch('/api/auth/profile').set(as()).send({ about: 'Weddings And Portraits' });
    assert.equal(res.status, 200);
    assert.equal(res.body.user.locationVerified, true);
  });

  it('the location cannot be removed', async () => {
    for (const body of [
      { latitude: null, longitude: null },
      { latitude: 0, longitude: 0 },
      { latitude: 'abc', longitude: 78.3 },
      { latitude: 120, longitude: 78.3 },
      { address: '   ' },
    ]) {
      const res = await request(app).patch('/api/auth/profile').set(as()).send(body);
      assert.equal(res.status, 400, JSON.stringify(body));
      assert.equal(res.body.code, 'LOCATION_REQUIRED');
    }
    const me = await request(app).get('/api/auth/me').set(as());
    assert.equal(me.body.user.latitude, 17.4965, 'nothing was changed');
  });
});
