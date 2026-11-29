'use strict';

/**
 * Real-time layer hardening: room authorization, device-targeted relay,
 * offline (pending) delivery, device-id ownership, and chat support endpoints.
 * Requires MONGODB_URI (same as the other chat integration suites).
 */

const assert = require('node:assert/strict');
const { describe, it, before, after } = require('node:test');
const mongoose = require('mongoose');
const jwt = require('jsonwebtoken');
const request = require('supertest');
const { io: ioClient } = require('socket.io-client');

process.env.JWT_SECRET = 'test-secret-security-suite-32chars!!';
process.env.NODE_ENV = 'test';

const { app, server } = require('../src/server');
const User = require('../src/models/User');
const UserDevice = require('../src/models/UserDevice');
const DeviceKeyBundle = require('../src/models/DeviceKeyBundle');
const Conversation = require('../src/models/Conversation');
const MessageEnvelope = require('../src/models/MessageEnvelope');
const MessageReport = require('../src/models/MessageReport');
const socketService = require('../src/services/socketService');

const ALICE = new mongoose.Types.ObjectId();
const BOB = new mongoose.Types.ObjectId();
const EVE = new mongoose.Types.ObjectId();
const DEV_ALICE = 'dev_rt_alice_0001';
const DEV_BOB = 'dev_rt_bob_0001';
const DEV_EVE = 'dev_rt_eve_0001';
const ALL_USERS = [ALICE, BOB, EVE];
const ALL_DEVICES = [DEV_ALICE, DEV_BOB, DEV_EVE];

const token = (id) => jwt.sign({ id: id.toString() }, process.env.JWT_SECRET, { algorithm: 'HS256', expiresIn: '1h' });
const tAlice = token(ALICE);
const tBob = token(BOB);
const tEve = token(EVE);

function connect(url, tok, deviceId) {
  const socket = ioClient(url, { auth: { token: tok, deviceId }, transports: ['websocket'], reconnection: false });
  return new Promise((resolve, reject) => {
    socket.on('connect', () => resolve(socket));
    socket.on('connect_error', reject);
  });
}

function sendAndAwaitAck(socket, payload) {
  return new Promise((resolve) => socket.emit('msg:send', payload, resolve));
}

async function cleanup() {
  await User.deleteMany({ _id: { $in: ALL_USERS } });
  await UserDevice.deleteMany({ $or: [{ deviceId: { $in: ALL_DEVICES } }, { userId: { $in: ALL_USERS } }] });
  await DeviceKeyBundle.deleteMany({ deviceId: { $in: ALL_DEVICES } });
  await Conversation.deleteMany({ participants: { $in: ALL_USERS } });
  await MessageEnvelope.deleteMany({ $or: [{ senderUserId: { $in: ALL_USERS } }, { recipientUserId: { $in: ALL_USERS } }] });
  await MessageReport.deleteMany({ reporterUserId: { $in: ALL_USERS } });
}

describe('Real-time layer hardening', () => {
  let url;
  let conversationId;

  before(async () => {
    if (mongoose.connection.readyState === 0 && process.env.MONGODB_URI) {
      await mongoose.connect(process.env.MONGODB_URI, { dbName: 'istudio_test_suite' });
    }
    await cleanup();
    await User.create([
      { _id: ALICE, username: 'rt_alice' },
      { _id: BOB, username: 'rt_bob' },
      { _id: EVE, username: 'rt_eve' },
    ]);
    await UserDevice.create([
      { userId: ALICE, deviceId: DEV_ALICE, platform: 'ios' },
      { userId: BOB, deviceId: DEV_BOB, platform: 'android' },
      { userId: EVE, deviceId: DEV_EVE, platform: 'android' },
    ]);
    await DeviceKeyBundle.create({
      userId: ALICE,
      deviceId: DEV_ALICE,
      identityKeys: { curve25519: 'RT_ALICE_CURVE', ed25519: 'RT_ALICE_ED' },
      bundleSignature: 'RT_ALICE_SIG',
    });
    const conv = await Conversation.findOrCreateDirectConversation(ALICE, BOB);
    conversationId = conv._id.toString();

    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    url = `http://127.0.0.1:${server.address().port}`;
  });

  after(async () => {
    await cleanup();
    const io = socketService.getIo();
    if (io) await io.close();
    await new Promise((resolve) => server.close(resolve));
    await mongoose.connection.close();
  });

  it('rejects conv:join from a non-participant and accepts a participant', async () => {
    const eve = await connect(url, tEve, DEV_EVE);
    const bob = await connect(url, tBob, DEV_BOB);
    const denied = await new Promise((resolve) => eve.emit('conv:join', { conversationId }, resolve));
    const allowed = await new Promise((resolve) => bob.emit('conv:join', { conversationId }, resolve));
    assert.equal(denied.success, false);
    assert.equal(denied.code, 'CONVERSATION_ACCESS_DENIED');
    assert.equal(allowed.success, true);
    eve.disconnect();
    bob.disconnect();
  });

  it('rejects msg:send to a recipient device that does not belong to the recipient', async () => {
    const alice = await connect(url, tAlice, DEV_ALICE);
    const ack = await sendAndAwaitAck(alice, {
      conversationId,
      recipientUserId: BOB.toString(),
      recipientDeviceId: `${BOB}_dev`,
      clientMessageId: 'rt_placeholder_device_1',
      olmPayload: { messageType: 0, ciphertext: 'CIPHERTEXT' },
    });
    assert.equal(ack.success, false);
    assert.equal(ack.code, 'RECIPIENT_DEVICE_NOT_FOUND');
    alice.disconnect();
  });

  it('relays only to the recipient device room, not to other conversation sockets', async () => {
    const alice = await connect(url, tAlice, DEV_ALICE);
    const bob = await connect(url, tBob, DEV_BOB);
    await new Promise((resolve) => alice.emit('conv:join', { conversationId }, resolve));

    let aliceGotOwnEnvelope = false;
    alice.on('msg:receive', () => { aliceGotOwnEnvelope = true; });
    const bobReceived = new Promise((resolve) => bob.on('msg:receive', resolve));

    const ack = await sendAndAwaitAck(alice, {
      conversationId,
      recipientUserId: BOB.toString(),
      recipientDeviceId: DEV_BOB,
      clientMessageId: 'rt_online_msg_0001',
      olmPayload: { messageType: 0, ciphertext: 'CIPHERTEXT_ONLINE' },
    });
    assert.equal(ack.success, true);
    const msg = await bobReceived;
    assert.equal(msg.clientMessageId, 'rt_online_msg_0001');
    await new Promise((resolve) => setTimeout(resolve, 150));
    assert.equal(aliceGotOwnEnvelope, false);
    alice.disconnect();
    bob.disconnect();
  });

  it('keeps messages for an offline device pending until msg:delivered', async () => {
    const alice = await connect(url, tAlice, DEV_ALICE);
    const ack = await sendAndAwaitAck(alice, {
      conversationId,
      recipientUserId: BOB.toString(),
      recipientDeviceId: DEV_BOB,
      clientMessageId: 'rt_offline_msg_0001',
      olmPayload: { messageType: 1, ciphertext: 'CIPHERTEXT_OFFLINE' },
    });
    assert.equal(ack.success, true);
    alice.disconnect();

    const pending = await request(app)
      .get('/api/chat/messages/pending')
      .set('Authorization', `Bearer ${tBob}`)
      .set('x-device-id', DEV_BOB);
    assert.equal(pending.status, 200);
    const ids = pending.body.messages.map((m) => m.clientMessageId);
    assert.ok(ids.includes('rt_offline_msg_0001'));
    const offline = pending.body.messages.find((m) => m.clientMessageId === 'rt_offline_msg_0001');
    assert.equal(offline.messageId, ack.messageId);

    // Alice must not see Bob's pending queue.
    const foreign = await request(app)
      .get('/api/chat/messages/pending')
      .set('Authorization', `Bearer ${tAlice}`)
      .set('x-device-id', DEV_ALICE);
    assert.equal(foreign.body.messages.some((m) => m.clientMessageId === 'rt_offline_msg_0001'), false);

    const bob = await connect(url, tBob, DEV_BOB);
    bob.emit('msg:delivered', { messageId: ack.messageId });
    await new Promise((resolve) => setTimeout(resolve, 200));
    bob.disconnect();

    const after = await request(app)
      .get('/api/chat/messages/pending')
      .set('Authorization', `Bearer ${tBob}`)
      .set('x-device-id', DEV_BOB);
    assert.equal(after.body.messages.some((m) => m.clientMessageId === 'rt_offline_msg_0001'), false);
  });

  it('refuses to re-register a deviceId owned by another account', async () => {
    const res = await request(app)
      .post('/api/chat/devices/register')
      .set('Authorization', `Bearer ${tEve}`)
      .send({ deviceId: DEV_BOB, platform: 'android' });
    assert.equal(res.status, 409);
    assert.equal(res.body.code, 'DEVICE_ID_CONFLICT');
    const device = await UserDevice.findOne({ deviceId: DEV_BOB });
    assert.equal(device.userId.toString(), BOB.toString());
  });

  it('stores push tokens only on the caller\'s own device', async () => {
    const own = await request(app)
      .post('/api/chat/notifications/register-token')
      .set('Authorization', `Bearer ${tBob}`)
      .send({ token: 'fcm-token-bob', deviceId: DEV_BOB, platform: 'android' });
    assert.equal(own.status, 200);
    const foreign = await request(app)
      .post('/api/chat/notifications/register-token')
      .set('Authorization', `Bearer ${tEve}`)
      .send({ token: 'fcm-token-eve', deviceId: DEV_BOB, platform: 'android' });
    assert.equal(foreign.status, 404);
    const device = await UserDevice.findOne({ deviceId: DEV_BOB });
    assert.equal(device.fcmPushToken, 'fcm-token-bob');

    await request(app)
      .post('/api/chat/notifications/unregister-token')
      .set('Authorization', `Bearer ${tBob}`)
      .send({ deviceId: DEV_BOB });
    const cleared = await UserDevice.findOne({ deviceId: DEV_BOB });
    assert.equal(cleared.fcmPushToken, null);
  });

  it('accepts reports only from conversation participants', async () => {
    const body = {
      reportId: 'report_rt_0001',
      conversationId,
      messageId: 'm1',
      senderUserId: ALICE.toString(),
      senderDeviceId: DEV_ALICE,
      reason: 'spam',
      messageTimestamp: new Date().toISOString(),
      userConsentGranted: true,
    };
    const ok = await request(app).post('/api/chat/reports/submit').set('Authorization', `Bearer ${tBob}`).send(body);
    assert.equal(ok.status, 201);
    const dup = await request(app).post('/api/chat/reports/submit').set('Authorization', `Bearer ${tBob}`).send(body);
    assert.equal(dup.status, 200);
    const outsider = await request(app)
      .post('/api/chat/reports/submit')
      .set('Authorization', `Bearer ${tEve}`)
      .send({ ...body, reportId: 'report_rt_0002' });
    assert.equal(outsider.status, 403);
  });

  it('uploads encrypted media and serves it back (local storage fallback)', async () => {
    const blob = Buffer.from([1, 2, 3, 4, 5, 6, 7, 8]);
    const up = await request(app)
      .post('/api/chat/media/upload')
      .set('Authorization', `Bearer ${tAlice}`)
      .attach('ciphertext', blob, { filename: 'x.bin', contentType: 'application/octet-stream' });
    assert.equal(up.status, 201);
    assert.match(up.body.url, /\/api\/chat\/media\/download\/enc_[a-f0-9]{32}\.bin$/);

    const path = new URL(up.body.url).pathname;
    const down = await request(app)
      .get(path)
      .set('Authorization', `Bearer ${tBob}`)
      .buffer(true)
      .parse((res, cb) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => cb(null, Buffer.concat(chunks)));
      });
    assert.equal(down.status, 200);
    assert.deepEqual(Buffer.from(down.body), blob);

    const traversal = await request(app).get('/api/chat/media/download/..%2F..%2Fpackage.json').set('Authorization', `Bearer ${tBob}`);
    assert.equal(traversal.status, 404);
  });
});
