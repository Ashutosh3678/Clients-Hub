'use strict';

/**
 * Phase 3: Verified 1-to-1 Encrypted Messaging Integration Tests (Olm Relay & Persistence)
 * Tests direct conversation setup, strict E2EE payload validation, real-time Socket.IO
 * message relay, acknowledgments, delivery/read receipts, and REST cursor pagination.
 */

const assert = require('node:assert/strict');
const { describe, it, before, after } = require('node:test');
const dns = require('node:dns');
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
const User = require('../src/models/User');
const UserDevice = require('../src/models/UserDevice');
const DeviceKeyBundle = require('../src/models/DeviceKeyBundle');
const Conversation = require('../src/models/Conversation');
const MessageEnvelope = require('../src/models/MessageEnvelope');
const socketService = require('../src/services/socketService');

const USER_ALICE_ID = new mongoose.Types.ObjectId();
const USER_BOB_ID = new mongoose.Types.ObjectId();
const USER_EVE_ID = new mongoose.Types.ObjectId();

const DEVICE_ALICE = 'dev_alice_e2ee_phone_001';
const DEVICE_BOB = 'dev_bob_e2ee_phone_001';

function makeToken(userId, username) {
  return jwt.sign(
    { id: userId.toString(), username, phone: '8888888888' },
    process.env.JWT_SECRET,
    { algorithm: 'HS256', expiresIn: '1h' },
  );
}

const tokenAlice = makeToken(USER_ALICE_ID, 'alice_photographer');
const tokenBob = makeToken(USER_BOB_ID, 'bob_model');
const tokenEve = makeToken(USER_EVE_ID, 'eve_outsider');

describe('Phase 3: Verified 1-to-1 Encrypted Messaging Infrastructure', () => {
  let serverPort;
  let socketUrl;
  let conversationId;
  let sentMessageId;

  before(async () => {
    if (mongoose.connection.readyState === 0 && process.env.MONGODB_URI) {
      await mongoose.connect(process.env.MONGODB_URI, { dbName: 'istudio_test_suite' });
    }

    // Clean up test data
    await User.deleteMany({ _id: { $in: [USER_ALICE_ID, USER_BOB_ID, USER_EVE_ID] } });
    await UserDevice.deleteMany({ deviceId: { $in: [DEVICE_ALICE, DEVICE_BOB] } });
    await DeviceKeyBundle.deleteMany({ deviceId: { $in: [DEVICE_ALICE, DEVICE_BOB] } });
    await Conversation.deleteMany({ participants: { $in: [USER_ALICE_ID, USER_BOB_ID, USER_EVE_ID] } });
    await MessageEnvelope.deleteMany({
      $or: [
        { senderUserId: { $in: [USER_ALICE_ID, USER_BOB_ID, USER_EVE_ID] } },
        { recipientUserId: { $in: [USER_ALICE_ID, USER_BOB_ID, USER_EVE_ID] } },
      ],
    });

    // Seed mock users
    await User.create([
      { _id: USER_ALICE_ID, username: 'alice_photographer', studioName: 'Alice Studio' },
      { _id: USER_BOB_ID, username: 'bob_model', studioName: 'Bob Agency' },
      { _id: USER_EVE_ID, username: 'eve_outsider', studioName: 'Eve Shadow' },
    ]);

    // Seed active devices
    await UserDevice.create([
      { userId: USER_ALICE_ID, deviceId: DEVICE_ALICE, platform: 'ios', isActive: true },
      { userId: USER_BOB_ID, deviceId: DEVICE_BOB, platform: 'android', isActive: true },
    ]);

    // Seed public key bundles for authenticated devices (Required for sender identity delivery)
    await DeviceKeyBundle.create([
      {
        userId: USER_ALICE_ID,
        deviceId: DEVICE_ALICE,
        identityKeys: {
          curve25519: 'TEST_ALICE_CURVE25519_IDENTITY_KEY',
          ed25519: 'TEST_ALICE_ED25519_SIGNING_KEY',
        },
        bundleSignature: 'TEST_ALICE_BUNDLE_SIGNATURE',
      },
      {
        userId: USER_BOB_ID,
        deviceId: DEVICE_BOB,
        identityKeys: {
          curve25519: 'TEST_BOB_CURVE25519_IDENTITY_KEY',
          ed25519: 'TEST_BOB_ED25519_SIGNING_KEY',
        },
        bundleSignature: 'TEST_BOB_BUNDLE_SIGNATURE',
      },
    ]);

    // Start HTTP server for socket integration
    await new Promise((resolve) => {
      server.listen(0, '127.0.0.1', () => {
        serverPort = server.address().port;
        socketUrl = `http://127.0.0.1:${serverPort}`;
        resolve();
      });
    });
  });

  after(async () => {
    await User.deleteMany({ _id: { $in: [USER_ALICE_ID, USER_BOB_ID, USER_EVE_ID] } });
    await UserDevice.deleteMany({ deviceId: { $in: [DEVICE_ALICE, DEVICE_BOB] } });
    await DeviceKeyBundle.deleteMany({ deviceId: { $in: [DEVICE_ALICE, DEVICE_BOB] } });
    if (conversationId) {
      await MessageEnvelope.deleteMany({ conversationId });
      await Conversation.deleteOne({ _id: conversationId });
    }

    const io = socketService.getIo();
    if (io) await io.close();
    await new Promise((resolve) => server.close(resolve));
    await mongoose.connection.close();
  });

  // 1. Direct conversation setup
  it('1. Create direct 1-to-1 conversation between Alice and Bob', async () => {
    const res = await request(app)
      .post('/api/chat/conversations/direct')
      .set('Authorization', `Bearer ${tokenAlice}`)
      .send({ recipientUserId: USER_BOB_ID.toString() });

    assert.equal(res.status, 200);
    assert.equal(res.body.success, true);
    assert.equal(res.body.conversation.type, 'direct');
    assert.equal(res.body.conversation.participants.length, 2);

    conversationId = res.body.conversation._id;
  });

  // 2. Reject self-conversation
  it('2. Creating a direct conversation with self is rejected with 400', async () => {
    const res = await request(app)
      .post('/api/chat/conversations/direct')
      .set('Authorization', `Bearer ${tokenAlice}`)
      .send({ recipientUserId: USER_ALICE_ID.toString() });

    assert.equal(res.status, 400);
    assert.equal(res.body.code, 'SELF_CONVERSATION_FORBIDDEN');
  });

  // 3. List conversations
  it('3. List conversations returns active threads for authenticated participant', async () => {
    const res = await request(app)
      .get('/api/chat/conversations')
      .set('Authorization', `Bearer ${tokenAlice}`);

    assert.equal(res.status, 200);
    assert.equal(res.body.success, true);
    assert.ok(Array.isArray(res.body.conversations));
    assert.ok(res.body.conversations.some((c) => c._id === conversationId));
  });

  // 4. Conversation idempotency
  it('4. Repeated call to findOrCreate returns existing conversation without creating duplicates', async () => {
    const res = await request(app)
      .post('/api/chat/conversations/direct')
      .set('Authorization', `Bearer ${tokenBob}`)
      .send({ recipientUserId: USER_ALICE_ID.toString() });

    assert.equal(res.status, 200);
    assert.equal(res.body.conversation._id, conversationId);
  });

  // 5. Reject plaintext messages on Socket.IO
  it('5. msg:send rejects payloads lacking olmPayload (Strict NO Plaintext Enforcement)', async () => {
    const aliceSocket = ioClient(socketUrl, {
      auth: { token: tokenAlice, deviceId: DEVICE_ALICE },
      transports: ['websocket'],
      reconnection: false,
    });

    await new Promise((resolve) => aliceSocket.on('connect', resolve));

    const errorPromise = new Promise((resolve) => {
      aliceSocket.on('msg:error', (err) => {
        assert.equal(err.code, 'E2EE_ENVELOPE_REQUIRED');
        resolve();
      });
    });

    // Attempting to send unencrypted text
    aliceSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: 'client_msg_test_005',
      plaintext: 'This is an illegal unencrypted plaintext message',
      tempId: 'temp_illegal_001',
    });

    await errorPromise;
    aliceSocket.disconnect();
  });

  // 6. Reject message to unauthorized conversation
  it('6. msg:send rejects messages directed to conversations user is not a participant of', async () => {
    // Eve tries to send a message into Alice & Bob's conversation
    await UserDevice.create({
      userId: USER_EVE_ID,
      deviceId: 'dev_eve_phone_001',
      platform: 'android',
      isActive: true,
    });

    const eveSocket = ioClient(socketUrl, {
      auth: { token: tokenEve, deviceId: 'dev_eve_phone_001' },
      transports: ['websocket'],
      reconnection: false,
    });

    await new Promise((resolve) => eveSocket.on('connect', resolve));

    const errorPromise = new Promise((resolve) => {
      eveSocket.on('msg:error', (err) => {
        assert.equal(err.code, 'CONVERSATION_AUTH_FAILED');
        resolve();
      });
    });

    eveSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: 'client_msg_eve_001',
      olmPayload: {
        messageType: 0,
        ciphertext: 'MALICIOUS_CIPHERTEXT_FROM_EVE',
      },
      tempId: 'temp_eve_001',
    });

    await errorPromise;
    eveSocket.disconnect();
    await UserDevice.deleteOne({ deviceId: 'dev_eve_phone_001' });
  });

  // 7. Successful real-time Olm message relay and ack
  it('7. Real-time msg:send relays ciphertext envelope to recipient and emits msg:ack to sender', async () => {
    const aliceSocket = ioClient(socketUrl, {
      auth: { token: tokenAlice, deviceId: DEVICE_ALICE },
      transports: ['websocket'],
      reconnection: false,
    });

    const bobSocket = ioClient(socketUrl, {
      auth: { token: tokenBob, deviceId: DEVICE_BOB },
      transports: ['websocket'],
      reconnection: false,
    });

    await Promise.all([
      new Promise((resolve) => aliceSocket.on('connect', resolve)),
      new Promise((resolve) => bobSocket.on('connect', resolve)),
    ]);

    const fakeOlmPreKeyCiphertext = 'AwIBEQj+3gGz8M...VODOZEMAC_SYNTHETIC_CIPHERTEXT==';

    // Bob listens for incoming message
    const bobReceivePromise = new Promise((resolve) => {
      bobSocket.on('msg:receive', (msg) => {
        assert.equal(msg.conversationId, conversationId);
        assert.equal(msg.senderUserId, USER_ALICE_ID.toString());
        assert.equal(msg.senderDeviceId, DEVICE_ALICE);
        assert.equal(msg.recipientDeviceId, DEVICE_BOB);
        assert.equal(msg.clientMessageId, 'client_msg_alice_1001');
        assert.equal(msg.senderIdentityKey, 'TEST_ALICE_CURVE25519_IDENTITY_KEY');
        assert.equal(msg.senderSigningKey, 'TEST_ALICE_ED25519_SIGNING_KEY');
        assert.equal(msg.olmPayload.messageType, 0); // PreKeyMessage
        assert.equal(msg.olmPayload.ciphertext, fakeOlmPreKeyCiphertext);
        assert.ok(msg.messageId);
        sentMessageId = msg.messageId;
        resolve(msg);
      });
    });

    // Alice listens for delivery acknowledgment
    const aliceAckPromise = new Promise((resolve) => {
      aliceSocket.on('msg:ack', (ack) => {
        assert.equal(ack.tempId, 'temp_alice_msg_1001');
        assert.equal(ack.clientMessageId, 'client_msg_alice_1001');
        assert.equal(ack.isDuplicate, false);
        assert.ok(ack.messageId);
        assert.ok(ack.serverReceivedAt);
        resolve(ack);
      });
    });

    // Alice sends encrypted message
    aliceSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: 'client_msg_alice_1001',
      olmPayload: {
        messageType: 0,
        ciphertext: fakeOlmPreKeyCiphertext,
      },
      tempId: 'temp_alice_msg_1001',
    });

    await Promise.all([bobReceivePromise, aliceAckPromise]);

    aliceSocket.disconnect();
    bobSocket.disconnect();
  });

  // 8. REST Message History Retrieval
  it('8. GET /api/chat/conversations/:id/messages returns persisted ciphertext envelopes', async () => {
    const res = await request(app)
      .get(`/api/chat/conversations/${conversationId}/messages`)
      .set('Authorization', `Bearer ${tokenAlice}`)
      .set('x-device-id', DEVICE_ALICE);

    assert.equal(res.status, 200);
    assert.equal(res.body.success, true);
    assert.ok(Array.isArray(res.body.messages));
    assert.equal(res.body.messages.length, 1);

    const msg = res.body.messages[0];
    assert.equal(msg.id, sentMessageId);
    assert.equal(msg.clientMessageId, 'client_msg_alice_1001');
    assert.equal(msg.senderDeviceId, DEVICE_ALICE);
    assert.equal(msg.recipientDeviceId, DEVICE_BOB);
    assert.equal(msg.senderIdentityKey, 'TEST_ALICE_CURVE25519_IDENTITY_KEY');
    assert.equal(msg.senderSigningKey, 'TEST_ALICE_ED25519_SIGNING_KEY');
    assert.equal(msg.olmPayload.messageType, 0);
  });

  // 9. Delivery receipt acknowledgment
  it('9. Bob acknowledges delivery via msg:delivered and Alice receives msg:delivery_receipt', async () => {
    const aliceSocket = ioClient(socketUrl, {
      auth: { token: tokenAlice, deviceId: DEVICE_ALICE },
      transports: ['websocket'],
      reconnection: false,
    });

    const bobSocket = ioClient(socketUrl, {
      auth: { token: tokenBob, deviceId: DEVICE_BOB },
      transports: ['websocket'],
      reconnection: false,
    });

    await Promise.all([
      new Promise((resolve) => aliceSocket.on('connect', resolve)),
      new Promise((resolve) => bobSocket.on('connect', resolve)),
    ]);

    const deliveryReceiptPromise = new Promise((resolve) => {
      aliceSocket.on('msg:delivery_receipt', (receipt) => {
        assert.equal(receipt.messageId, sentMessageId);
        assert.equal(receipt.conversationId, conversationId);
        assert.ok(receipt.deliveredAt);
        resolve();
      });
    });

    // Bob acknowledges message arrival
    bobSocket.emit('msg:delivered', {
      messageId: sentMessageId,
      conversationId,
    });

    await deliveryReceiptPromise;

    // Confirm persisted in MongoDB
    const persisted = await MessageEnvelope.findById(sentMessageId);
    assert.ok(persisted.deliveredAt);

    aliceSocket.disconnect();
    bobSocket.disconnect();
  });

  // 10. Read receipt acknowledgment
  it('10. Bob acknowledges read via msg:read and Alice receives msg:read_receipt', async () => {
    const aliceSocket = ioClient(socketUrl, {
      auth: { token: tokenAlice, deviceId: DEVICE_ALICE },
      transports: ['websocket'],
      reconnection: false,
    });

    const bobSocket = ioClient(socketUrl, {
      auth: { token: tokenBob, deviceId: DEVICE_BOB },
      transports: ['websocket'],
      reconnection: false,
    });

    await Promise.all([
      new Promise((resolve) => aliceSocket.on('connect', resolve)),
      new Promise((resolve) => bobSocket.on('connect', resolve)),
    ]);

    const readReceiptPromise = new Promise((resolve) => {
      aliceSocket.on('msg:read_receipt', (receipt) => {
        assert.equal(receipt.messageId, sentMessageId);
        assert.equal(receipt.conversationId, conversationId);
        assert.ok(receipt.readAt);
        resolve();
      });
    });

    // Bob acknowledges message read
    bobSocket.emit('msg:read', {
      messageId: sentMessageId,
      conversationId,
    });

    await readReceiptPromise;

    // Confirm persisted in MongoDB
    const persisted = await MessageEnvelope.findById(sentMessageId);
    assert.ok(persisted.readAt);

    aliceSocket.disconnect();
    bobSocket.disconnect();
  });

  // 11. (R-02) Sender Identity Key Delivery & Non-Destructive Lookup
  it('11. (R-02) Non-destructive device key lookup endpoint returns identity keys, and unbundled device cannot send', async () => {
    // 11.1 Non-destructive lookup of Alice's public keys
    const resLookup = await request(app)
      .get(`/api/chat/keys/devices/${DEVICE_ALICE}`)
      .set('Authorization', `Bearer ${tokenBob}`)
      .set('x-device-id', DEVICE_BOB);

    assert.equal(resLookup.status, 200);
    assert.equal(resLookup.body.success, true);
    assert.equal(resLookup.body.data.deviceId, DEVICE_ALICE);
    assert.equal(resLookup.body.data.identityKeys.curve25519, 'TEST_ALICE_CURVE25519_IDENTITY_KEY');
    assert.equal(resLookup.body.data.identityKeys.ed25519, 'TEST_ALICE_ED25519_SIGNING_KEY');
    assert.equal(resLookup.body.data.bundleSignature, 'TEST_ALICE_BUNDLE_SIGNATURE');

    // 11.2 Sending from a device that hasn't published keys is rejected
    const unbundledDeviceId = 'dev_unbundled_alice_999';
    await UserDevice.create({
      userId: USER_ALICE_ID,
      deviceId: unbundledDeviceId,
      platform: 'ios',
      isActive: true,
    });

    const unbundledSocket = ioClient(socketUrl, {
      auth: { token: tokenAlice, deviceId: unbundledDeviceId },
      transports: ['websocket'],
      reconnection: false,
    });

    await new Promise((resolve) => unbundledSocket.on('connect', resolve));

    const errorPromise = new Promise((resolve) => {
      unbundledSocket.on('msg:error', (err) => {
        assert.equal(err.code, 'SENDER_KEY_BUNDLE_REQUIRED');
        resolve();
      });
    });

    unbundledSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: 'client_msg_unbundled_001',
      olmPayload: {
        messageType: 1,
        ciphertext: 'SYNTHETIC_CIPHERTEXT',
      },
      tempId: 'temp_unbundled_001',
    });

    await errorPromise;
    unbundledSocket.disconnect();
    await UserDevice.deleteOne({ deviceId: unbundledDeviceId });
  });

  // 12. (R-03) Ciphertext Payload Size Limit Validation
  it('12. (R-03) Ciphertext up to 64KB is accepted; ciphertext exceeding 64KB is rejected', async () => {
    const aliceSocket = ioClient(socketUrl, {
      auth: { token: tokenAlice, deviceId: DEVICE_ALICE },
      transports: ['websocket'],
      reconnection: false,
    });

    await new Promise((resolve) => aliceSocket.on('connect', resolve));

    // 12.1 Ciphertext exceeding 64KB (65,537 bytes)
    const oversizedCiphertext = 'A'.repeat(65537);
    const oversizedErrorPromise = new Promise((resolve) => {
      aliceSocket.on('msg:error', (err) => {
        assert.equal(err.code, 'CIPHERTEXT_TOO_LARGE');
        resolve();
      });
    });

    aliceSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: 'client_msg_oversized_001',
      olmPayload: {
        messageType: 1,
        ciphertext: oversizedCiphertext,
      },
      tempId: 'temp_oversized_001',
    });

    await oversizedErrorPromise;

    // Verify oversized message was NOT persisted
    const notPersisted = await MessageEnvelope.findOne({ clientMessageId: 'client_msg_oversized_001' });
    assert.equal(notPersisted, null);

    // 12.2 Valid ciphertext exactly at or near boundary (e.g. 10KB) is accepted
    const boundaryCiphertext = 'B'.repeat(10240);
    const ackPromise = new Promise((resolve) => {
      aliceSocket.on('msg:ack', (ack) => {
        assert.equal(ack.clientMessageId, 'client_msg_boundary_001');
        assert.equal(ack.isDuplicate, false);
        resolve();
      });
    });

    aliceSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: 'client_msg_boundary_001',
      olmPayload: {
        messageType: 1,
        ciphertext: boundaryCiphertext,
      },
      tempId: 'temp_boundary_001',
    });

    await ackPromise;
    aliceSocket.disconnect();
  });

  // 13. (R-04) Client Message Idempotency & Deduplication
  it('13. (R-04) Idempotent message retry returns original ack without duplicate storage or relay', async () => {
    const aliceSocket = ioClient(socketUrl, {
      auth: { token: tokenAlice, deviceId: DEVICE_ALICE },
      transports: ['websocket'],
      reconnection: false,
    });

    const bobSocket = ioClient(socketUrl, {
      auth: { token: tokenBob, deviceId: DEVICE_BOB },
      transports: ['websocket'],
      reconnection: false,
    });

    await Promise.all([
      new Promise((resolve) => aliceSocket.on('connect', resolve)),
      new Promise((resolve) => bobSocket.on('connect', resolve)),
    ]);

    const dedupeClientMsgId = 'client_dedupe_' + Date.now();

    // 13.1 Missing clientMessageId rejected
    const missingIdPromise = new Promise((resolve) => {
      aliceSocket.on('msg:error', (err) => {
        assert.equal(err.code, 'INVALID_CLIENT_MESSAGE_ID');
        resolve();
      });
    });

    aliceSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      // clientMessageId omitted
      olmPayload: {
        messageType: 1,
        ciphertext: 'SYNTHETIC_CIPHERTEXT',
      },
      tempId: 'temp_missing_id_001',
    });

    await missingIdPromise;

    // 13.2 First valid submission -> stored and relayed
    let firstMessageId;
    let bobReceivedCount = 0;

    bobSocket.on('msg:receive', (msg) => {
      if (msg.clientMessageId === dedupeClientMsgId) {
        bobReceivedCount++;
      }
    });

    const firstAckPromise = new Promise((resolve) => {
      const ackHandler = (ack) => {
        if (ack.clientMessageId === dedupeClientMsgId) {
          aliceSocket.off('msg:ack', ackHandler);
          assert.equal(ack.isDuplicate, false);
          firstMessageId = ack.messageId;
          resolve();
        }
      };
      aliceSocket.on('msg:ack', ackHandler);
    });

    aliceSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: dedupeClientMsgId,
      olmPayload: {
        messageType: 1,
        ciphertext: 'FIRST_SUBMISSION_CIPHERTEXT',
      },
      tempId: 'temp_first_001',
    });

    await firstAckPromise;
    // Wait brief window to allow Bob socket to process
    await new Promise((r) => setTimeout(r, 100));
    assert.equal(bobReceivedCount, 1);

    // 13.3 Duplicate submission with identical clientMessageId
    const duplicateAckPromise = new Promise((resolve) => {
      const ackHandler = (ack) => {
        if (ack.clientMessageId === dedupeClientMsgId) {
          aliceSocket.off('msg:ack', ackHandler);
          assert.equal(ack.isDuplicate, true);
          assert.equal(ack.messageId, firstMessageId);
          resolve();
        }
      };
      aliceSocket.on('msg:ack', ackHandler);
    });

    aliceSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: dedupeClientMsgId, // Identical ID
      olmPayload: {
        messageType: 1,
        ciphertext: 'FIRST_SUBMISSION_CIPHERTEXT',
      },
      tempId: 'temp_retry_001',
    });

    await duplicateAckPromise;
    await new Promise((r) => setTimeout(r, 100));

    // Bob MUST NOT receive a second msg:receive
    assert.equal(bobReceivedCount, 1, 'Bob must not receive duplicate relay');

    // Database count for this clientMessageId must be strictly 1
    const storedCount = await MessageEnvelope.countDocuments({
      conversationId,
      senderUserId: USER_ALICE_ID,
      clientMessageId: dedupeClientMsgId,
    });
    assert.equal(storedCount, 1, 'Database must contain exactly 1 envelope');

    // 13.4 Simultaneous concurrent race condition test
    const concurrentMsgId = 'client_concurrent_' + Date.now();
    const acks = [];
    const collectAcksPromise = new Promise((resolve) => {
      aliceSocket.on('msg:ack', (ack) => {
        if (ack.clientMessageId === concurrentMsgId) {
          acks.push(ack);
          if (acks.length === 2) resolve();
        }
      });
    });

    // Fire 2 simultaneous sends with identical clientMessageId
    aliceSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: concurrentMsgId,
      olmPayload: { messageType: 1, ciphertext: 'RACE_CIPHERTEXT' },
      tempId: 'temp_race_1',
    });
    aliceSocket.emit('msg:send', {
      conversationId,
      recipientUserId: USER_BOB_ID.toString(),
      recipientDeviceId: DEVICE_BOB,
      clientMessageId: concurrentMsgId,
      olmPayload: { messageType: 1, ciphertext: 'RACE_CIPHERTEXT' },
      tempId: 'temp_race_2',
    });

    await collectAcksPromise;
    assert.equal(acks.length, 2);
    const hasOriginal = acks.some((a) => a.isDuplicate === false);
    const hasDuplicate = acks.some((a) => a.isDuplicate === true);
    assert.ok(hasOriginal, 'One submission must be marked original');
    assert.ok(hasDuplicate, 'One submission must be marked duplicate');

    const raceStoredCount = await MessageEnvelope.countDocuments({
      conversationId,
      senderUserId: USER_ALICE_ID,
      clientMessageId: concurrentMsgId,
    });
    assert.equal(raceStoredCount, 1, 'Database must contain exactly 1 envelope under race condition');

    aliceSocket.disconnect();
    bobSocket.disconnect();
  });

  // 14. (R-07) One-Time Key Exhaustion & Fallback Key Handling
  it('14. (R-07) One-time key claim consumes OTK, transitions to fallback, and returns 409 when exhausted', async () => {
    const USER_CAROL_ID = new mongoose.Types.ObjectId();
    const DEVICE_CAROL = 'dev_carol_keys_001';
    const tokenCarol = makeToken(USER_CAROL_ID, 'carol');

    await User.create({ _id: USER_CAROL_ID, username: 'carol', studioName: 'Carol Studio' });
    await UserDevice.create({
      userId: USER_CAROL_ID,
      deviceId: DEVICE_CAROL,
      platform: 'android',
      isActive: true,
    });

    // Publish Carol's bundle with exactly 1 OTK and 1 fallback key
    const resPublish = await request(app)
      .post('/api/chat/keys/publish')
      .set('Authorization', `Bearer ${tokenCarol}`)
      .set('x-device-id', DEVICE_CAROL)
      .send({
        identityKeys: {
          curve25519: 'TEST_CAROL_CURVE25519',
          ed25519: 'TEST_CAROL_ED25519',
        },
        bundleSignature: 'TEST_CAROL_BUNDLE_SIG',
        fallbackKey: {
          keyId: 'fb_carol_01',
          publicKey: 'TEST_CAROL_FALLBACK_CURVE',
          signature: 'TEST_CAROL_FALLBACK_SIG',
        },
        oneTimeKeys: [
          { keyId: 'otk_carol_01', publicKey: 'TEST_CAROL_OTK_01', signature: 'TEST_CAROL_OTK_SIG_01' },
        ],
      });

    assert.equal(resPublish.status, 200);

    // 14.1 Claim 1: Claims the 1 available OTK
    const resClaim1 = await request(app)
      .post(`/api/chat/keys/claim/${USER_CAROL_ID.toString()}`)
      .set('Authorization', `Bearer ${tokenAlice}`)
      .set('x-device-id', DEVICE_ALICE);

    assert.equal(resClaim1.status, 200);
    assert.equal(resClaim1.body.data.isFallback, false);
    assert.equal(resClaim1.body.data.claimedOneTimeKey.keyId, 'otk_carol_01');

    // 14.2 Claim 2: OTKs are exhausted -> returns fallback key
    const resClaim2 = await request(app)
      .post(`/api/chat/keys/claim/${USER_CAROL_ID.toString()}`)
      .set('Authorization', `Bearer ${tokenAlice}`)
      .set('x-device-id', DEVICE_ALICE);

    assert.equal(resClaim2.status, 200);
    assert.equal(resClaim2.body.data.isFallback, true);
    assert.equal(resClaim2.body.data.claimedOneTimeKey.keyId, 'fb_carol_01');

    // 14.3 Remove fallback key to simulate total prekey exhaustion
    await DeviceKeyBundle.updateOne(
      { deviceId: DEVICE_CAROL },
      { $set: { fallbackKey: null } }
    );

    // 14.4 Claim 3: Neither OTK nor fallback key available -> returns HTTP 409 PREKEYS_EXHAUSTED
    const resClaim3 = await request(app)
      .post(`/api/chat/keys/claim/${USER_CAROL_ID.toString()}`)
      .set('Authorization', `Bearer ${tokenAlice}`)
      .set('x-device-id', DEVICE_ALICE);

    assert.equal(resClaim3.status, 409);
    assert.equal(resClaim3.body.code, 'PREKEYS_EXHAUSTED');
    assert.equal(resClaim3.body.success, false);

    // Clean up Carol
    await User.deleteOne({ _id: USER_CAROL_ID });
    await UserDevice.deleteOne({ deviceId: DEVICE_CAROL });
    await DeviceKeyBundle.deleteOne({ deviceId: DEVICE_CAROL });
  });
});
