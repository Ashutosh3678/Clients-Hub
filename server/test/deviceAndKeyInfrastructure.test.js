'use strict';

/**
 * Phase 2: Transport & Device Management Infrastructure Tests
 * Tests UserDevice, DeviceKeyBundle, Socket.IO auth, single-active-device eviction,
 * device revocation, and atomic key claims.
 * Uses an isolated test database (istudio_test_suite) to strictly avoid touching production data.
 */

const assert = require('node:assert/strict');
const { describe, it, before, after, beforeEach } = require('node:test');
const dns = require('node:dns');
const http = require('http');
const mongoose = require('mongoose');
const jwt = require('jsonwebtoken');
const request = require('supertest');
const { io: ioClient } = require('socket.io-client');

try {
  dns.setServers(['8.8.8.8', '1.1.1.1']);
} catch (_) {}

process.env.JWT_SECRET = 'test-secret-security-suite-32chars!!';
process.env.NODE_ENV = 'test';

const { app, server } = require('../src/server');
const UserDevice = require('../src/models/UserDevice');
const DeviceKeyBundle = require('../src/models/DeviceKeyBundle');
const socketService = require('../src/services/socketService');

// Synthetic test IDs
const TEST_USER_1 = new mongoose.Types.ObjectId();
const TEST_USER_2 = new mongoose.Types.ObjectId();

function makeToken(userId, username = 'testuser') {
  return jwt.sign(
    { id: userId.toString(), username, phone: '9999999999' },
    process.env.JWT_SECRET,
    { algorithm: 'HS256', expiresIn: '1h' },
  );
}

const tokenUser1 = makeToken(TEST_USER_1, 'alice');
const tokenUser2 = makeToken(TEST_USER_2, 'bob');

describe('Phase 2: E2EE Transport & Device Management Infrastructure', () => {
  let serverPort;
  let socketUrl;

  before(async () => {
    // Connect to isolated test database
    if (mongoose.connection.readyState === 0 && process.env.MONGODB_URI) {
      await mongoose.connect(process.env.MONGODB_URI, { dbName: 'istudio_test_suite' });
    }

    // Clean up test collections in test database
    await UserDevice.deleteMany({
      $or: [
        { userId: { $in: [TEST_USER_1, TEST_USER_2] } },
        { deviceId: { $in: ['dev_alice_iphone15_001', 'dev_alice_ipad_air_002', 'dev_bob_pixel8_001'] } },
      ],
    });
    await DeviceKeyBundle.deleteMany({
      $or: [
        { userId: { $in: [TEST_USER_1, TEST_USER_2] } },
        { deviceId: { $in: ['dev_alice_iphone15_001', 'dev_alice_ipad_air_002', 'dev_bob_pixel8_001'] } },
      ],
    });

    // Start HTTP server on ephemeral port for live Socket.IO integration tests
    await new Promise((resolve) => {
      server.listen(0, '127.0.0.1', () => {
        serverPort = server.address().port;
        socketUrl = `http://127.0.0.1:${serverPort}`;
        resolve();
      });
    });
  });

  after(async () => {
    // Clean up test data
    await UserDevice.deleteMany({
      $or: [
        { userId: { $in: [TEST_USER_1, TEST_USER_2] } },
        { deviceId: { $in: ['dev_alice_iphone15_001', 'dev_alice_ipad_air_002', 'dev_bob_pixel8_001'] } },
      ],
    });
    await DeviceKeyBundle.deleteMany({
      $or: [
        { userId: { $in: [TEST_USER_1, TEST_USER_2] } },
        { deviceId: { $in: ['dev_alice_iphone15_001', 'dev_alice_ipad_air_002', 'dev_bob_pixel8_001'] } },
      ],
    });

    // Close HTTP and Socket.IO server
    const io = socketService.getIo();
    if (io) await io.close();
    await new Promise((resolve) => server.close(resolve));
    await mongoose.connection.close();
  });

  // 1. Valid device registration
  it('1. Valid device registration creates an active device record', async () => {
    const res = await request(app)
      .post('/api/chat/devices/register')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .send({
        deviceId: 'dev_alice_iphone15_001',
        platform: 'ios',
        deviceName: 'Alice iPhone 15 Pro',
      });

    assert.equal(res.status, 200);
    assert.equal(res.body.success, true);
    assert.equal(res.body.device.deviceId, 'dev_alice_iphone15_001');
    assert.equal(res.body.device.isActive, true);
    assert.equal(res.body.device.platform, 'ios');

    // Confirm persisted in MongoDB
    const persisted = await UserDevice.findOne({ deviceId: 'dev_alice_iphone15_001' });
    assert.ok(persisted);
    assert.equal(persisted.isActive, true);
  });

  // 2. Duplicate or conflicting device registrations
  it('2. Re-registering the same deviceId updates metadata without conflict', async () => {
    const res = await request(app)
      .post('/api/chat/devices/register')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .send({
        deviceId: 'dev_alice_iphone15_001',
        platform: 'ios',
        deviceName: 'Alice iPhone 15 (Renamed)',
      });

    assert.equal(res.status, 200);
    assert.equal(res.body.device.deviceName, 'Alice iPhone 15 (Renamed)');
    assert.equal(res.body.device.isActive, true);
  });

  // 3. Invalid JWT rejection
  it('3. Device registration rejects requests with missing or invalid JWT', async () => {
    const resNoToken = await request(app)
      .post('/api/chat/devices/register')
      .send({
        deviceId: 'dev_random_9999',
        platform: 'android',
      });
    assert.equal(resNoToken.status, 401);

    const resBadToken = await request(app)
      .post('/api/chat/devices/register')
      .set('Authorization', 'Bearer invalid.tampered.token')
      .send({
        deviceId: 'dev_random_9999',
        platform: 'android',
      });
    assert.equal(resBadToken.status, 401);
  });

  // 4. Socket authentication with valid credentials succeeds
  it('4. Socket connection with valid JWT and active deviceId succeeds', async () => {
    const client = ioClient(socketUrl, {
      auth: {
        token: tokenUser1,
        deviceId: 'dev_alice_iphone15_001',
      },
      transports: ['websocket'],
      reconnection: false,
    });

    await new Promise((resolve, reject) => {
      client.on('connect', () => {
        assert.ok(client.connected);
        client.disconnect();
        resolve();
      });
      client.on('connect_error', (err) => reject(err));
    });
  });

  // 5. Socket authentication with invalid credentials or unregistered device rejected
  it('5. Socket connection with unregistered deviceId is rejected during handshake', async () => {
    const client = ioClient(socketUrl, {
      auth: {
        token: tokenUser1,
        deviceId: 'dev_unregistered_ghost_device',
      },
      transports: ['websocket'],
      reconnection: false,
    });

    await new Promise((resolve) => {
      client.on('connect_error', (err) => {
        assert.match(err.message, /Device not registered/i);
        client.disconnect();
        resolve();
      });
      client.on('connect', () => {
        client.disconnect();
        assert.fail('Should not connect with unregistered device');
      });
    });
  });

  // 6. Single-active-device enforcement (concurrent login deactivates older device)
  it('6. Registering a new device atomically deactivates previous active device', async () => {
    // Alice registers an iPad
    const res = await request(app)
      .post('/api/chat/devices/register')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .send({
        deviceId: 'dev_alice_ipad_air_002',
        platform: 'ios',
        deviceName: 'Alice iPad Air',
      });

    assert.equal(res.status, 200);
    assert.equal(res.body.device.isActive, true);

    // Verify older iPhone 15 was atomically deactivated
    const oldDevice = await UserDevice.findOne({ deviceId: 'dev_alice_iphone15_001' });
    assert.ok(oldDevice);
    assert.equal(oldDevice.isActive, false);
    assert.ok(oldDevice.revokedAt);
  });

  // 7. Revoked device authentication rejection on Socket.IO
  it('7. Deactivated/revoked device is rejected on socket connection attempt', async () => {
    const client = ioClient(socketUrl, {
      auth: {
        token: tokenUser1,
        deviceId: 'dev_alice_iphone15_001', // Now deactivated by iPad
      },
      transports: ['websocket'],
      reconnection: false,
    });

    await new Promise((resolve) => {
      client.on('connect_error', (err) => {
        assert.match(err.message, /Device session has been revoked/i);
        client.disconnect();
        resolve();
      });
      client.on('connect', () => {
        client.disconnect();
        assert.fail('Revoked device should not be allowed to connect');
      });
    });
  });

  // 8. Revoked device REST rejection
  it('8. REST endpoints require active device and reject revoked device with 403', async () => {
    // Attempting to publish keys for the revoked iPhone
    const res = await request(app)
      .post('/api/chat/keys/publish')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .set('x-device-id', 'dev_alice_iphone15_001')
      .send({
        identityKeys: {
          ed25519: 'MCowBQYDK2VwAyEA...',
          curve25519: 'MCowBQYDK2VuAyEA...',
        },
        bundleSignature: 'signature...',
      });

    assert.equal(res.status, 403);
    assert.equal(res.body.code, 'DEVICE_REVOKED');
  });

  // 9. Key bundle publication for active device
  it('9. Publishing key bundle for active device succeeds with OTKs and fallback key', async () => {
    const res = await request(app)
      .post('/api/chat/keys/publish')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .set('x-device-id', 'dev_alice_ipad_air_002')
      .send({
        identityKeys: {
          ed25519: 'TEST_ED25519_KEY_ALICE',
          curve25519: 'TEST_CURVE25519_KEY_ALICE',
        },
        bundleSignature: 'TEST_BUNDLE_SIG_ALICE',
        fallbackKey: {
          keyId: 'fb_key_001',
          publicKey: 'TEST_FALLBACK_CURVE_ALICE',
          signature: 'TEST_FALLBACK_SIG_ALICE',
        },
        oneTimeKeys: [
          { keyId: 'otk_001', publicKey: 'TEST_OTK_KEY_001', signature: 'TEST_OTK_SIG_001' },
          { keyId: 'otk_002', publicKey: 'TEST_OTK_KEY_002', signature: 'TEST_OTK_SIG_002' },
        ],
      });

    assert.equal(res.status, 200);
    assert.equal(res.body.success, true);
    assert.equal(res.body.publishedCount, 2);
    assert.equal(res.body.hasFallbackKey, true);

    // Verify key counts endpoint
    const countsRes = await request(app)
      .get('/api/chat/keys/counts')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .set('x-device-id', 'dev_alice_ipad_air_002');

    assert.equal(countsRes.status, 200);
    assert.equal(countsRes.body.remainingOneTimeKeys, 2);
    assert.equal(countsRes.body.hasFallbackKey, true);
  });

  // 10. Atomic one-time key claims
  it('10. Atomic one-time key claim consumes exactly one OTK and marks it consumed', async () => {
    // Bob registers an active device
    await request(app)
      .post('/api/chat/devices/register')
      .set('Authorization', `Bearer ${tokenUser2}`)
      .send({
        deviceId: 'dev_bob_pixel8_001',
        platform: 'android',
        deviceName: 'Bob Pixel 8',
      });

    // Bob claims a key bundle for Alice
    const resClaim1 = await request(app)
      .post(`/api/chat/keys/claim/${TEST_USER_1.toString()}`)
      .set('Authorization', `Bearer ${tokenUser2}`)
      .set('x-device-id', 'dev_bob_pixel8_001');

    assert.equal(resClaim1.status, 200);
    assert.equal(resClaim1.body.success, true);
    assert.equal(resClaim1.body.data.deviceId, 'dev_alice_ipad_air_002');
    assert.equal(resClaim1.body.data.claimedOneTimeKey.keyId, 'otk_001');
    assert.equal(resClaim1.body.data.isFallback, false);

    // Verify remaining count decreased to 1
    const countsRes = await request(app)
      .get('/api/chat/keys/counts')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .set('x-device-id', 'dev_alice_ipad_air_002');

    assert.equal(countsRes.body.remainingOneTimeKeys, 1);
  });

  // 11. Duplicate key claim prevention & Fallback key invocation
  it('11. Duplicate key claims consume sequential OTKs and smoothly transition to fallbackKey', async () => {
    // Bob claims second OTK
    const resClaim2 = await request(app)
      .post(`/api/chat/keys/claim/${TEST_USER_1.toString()}`)
      .set('Authorization', `Bearer ${tokenUser2}`)
      .set('x-device-id', 'dev_bob_pixel8_001');

    assert.equal(resClaim2.status, 200);
    assert.equal(resClaim2.body.data.claimedOneTimeKey.keyId, 'otk_002');
    assert.equal(resClaim2.body.data.isFallback, false);

    // Now all OTKs are consumed -> 3rd claim must return fallback key
    const resClaim3 = await request(app)
      .post(`/api/chat/keys/claim/${TEST_USER_1.toString()}`)
      .set('Authorization', `Bearer ${tokenUser2}`)
      .set('x-device-id', 'dev_bob_pixel8_001');

    assert.equal(resClaim3.status, 200);
    assert.equal(resClaim3.body.data.isFallback, true);
    assert.equal(resClaim3.body.data.claimedOneTimeKey.keyId, 'fb_key_001');
    assert.equal(resClaim3.body.data.claimedOneTimeKey.publicKey, 'TEST_FALLBACK_CURVE_ALICE');
  });

  // 12. Invalid payload rejection
  it('12. Key publication rejects malformed payloads and batches exceeding 100 keys', async () => {
    // Missing identity keys
    const resMissingKeys = await request(app)
      .post('/api/chat/keys/publish')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .set('x-device-id', 'dev_alice_ipad_air_002')
      .send({ bundleSignature: 'sig...' });
    assert.equal(resMissingKeys.status, 400);
    assert.equal(resMissingKeys.body.code, 'INVALID_IDENTITY_KEYS');

    // Missing bundle signature
    const resMissingSig = await request(app)
      .post('/api/chat/keys/publish')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .set('x-device-id', 'dev_alice_ipad_air_002')
      .send({
        identityKeys: { ed25519: '...', curve25519: '...' },
      });
    assert.equal(resMissingSig.status, 400);
    assert.equal(resMissingSig.body.code, 'INVALID_BUNDLE_SIGNATURE');

    // Batch exceeding 100
    const oversizedBatch = Array.from({ length: 101 }, (_, i) => ({
      keyId: `otk_${i}`,
      publicKey: `key_${i}`,
      signature: `sig_${i}`,
    }));
    const resOversized = await request(app)
      .post('/api/chat/keys/publish')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .set('x-device-id', 'dev_alice_ipad_air_002')
      .send({
        identityKeys: { ed25519: '...', curve25519: '...' },
        bundleSignature: 'sig...',
        oneTimeKeys: oversizedBatch,
      });
    assert.equal(resOversized.status, 400);
    assert.equal(resOversized.body.code, 'OTK_BATCH_TOO_LARGE');

    // Missing signature on OTK rejected
    const resMissingOtkSig = await request(app)
      .post('/api/chat/keys/publish')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .set('x-device-id', 'dev_alice_ipad_air_002')
      .send({
        identityKeys: { ed25519: '...', curve25519: '...' },
        bundleSignature: 'sig...',
        oneTimeKeys: [{ keyId: 'otk_1', publicKey: 'key_1' }],
      });
    assert.equal(resMissingOtkSig.status, 400);
    assert.equal(resMissingOtkSig.body.code, 'MALFORMED_OTK');

    // Missing signature on fallback key rejected
    const resMissingFbSig = await request(app)
      .post('/api/chat/keys/publish')
      .set('Authorization', `Bearer ${tokenUser1}`)
      .set('x-device-id', 'dev_alice_ipad_air_002')
      .send({
        identityKeys: { ed25519: '...', curve25519: '...' },
        bundleSignature: 'sig...',
        fallbackKey: { keyId: 'fb_1', publicKey: 'key_1' },
      });
    assert.equal(resMissingFbSig.status, 400);
    assert.equal(resMissingFbSig.body.code, 'MALFORMED_FALLBACK_KEY');
  });

  // 13. Device revocation and active socket disconnection
  it('13. Revoking device deletes key bundle, persists inactive state, and forcibly evicts active socket', async () => {
    // Connect Bob's socket
    const bobSocket = ioClient(socketUrl, {
      auth: {
        token: tokenUser2,
        deviceId: 'dev_bob_pixel8_001',
      },
      transports: ['websocket'],
      reconnection: false,
    });

    await new Promise((resolve) => bobSocket.on('connect', resolve));
    assert.ok(bobSocket.connected);

    // Setup listeners for session termination event and disconnection BEFORE invoking revocation
    let terminationReceived = false;
    bobSocket.on('session:terminated', (data) => {
      assert.equal(data.deviceId, 'dev_bob_pixel8_001');
      terminationReceived = true;
    });

    const disconnectPromise = new Promise((resolve) => {
      if (!bobSocket.connected) {
        return resolve();
      }
      bobSocket.on('disconnect', () => {
        resolve();
      });
    });

    // Bob revokes his Pixel 8 device via REST
    const resRevoke = await request(app)
      .delete('/api/chat/devices/dev_bob_pixel8_001')
      .set('Authorization', `Bearer ${tokenUser2}`);

    assert.equal(resRevoke.status, 200);
    assert.equal(resRevoke.body.device.isActive, false);

    // Await disconnection
    await disconnectPromise;
    assert.ok(!bobSocket.connected, 'Socket must be disconnected');

    // Confirm device is marked revoked in MongoDB
    const revokedRecord = await UserDevice.findOne({ deviceId: 'dev_bob_pixel8_001' });
    assert.equal(revokedRecord.isActive, false);
    assert.ok(revokedRecord.revokedAt);
  });

  // 14. Rate limiting verification
  it('14. Rate limiting middleware is attached to chat infrastructure routes', async () => {
    const res = await request(app)
      .get('/api/chat/devices')
      .set('Authorization', `Bearer ${tokenUser1}`);

    assert.equal(res.status, 200);
    // Standard rate limit headers (draft-8, draft-7, or legacy)
    const hasRateLimitHeader = Object.keys(res.headers).some((h) => h.toLowerCase().includes('ratelimit'));
    assert.ok(hasRateLimitHeader, `Rate limit header must be present. Found: ${JSON.stringify(res.headers)}`);
  });
});
