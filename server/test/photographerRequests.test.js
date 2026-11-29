'use strict';

const assert = require('node:assert/strict');
const { describe, it, before, beforeEach } = require('node:test');
const request = require('supertest');
const jwt = require('jsonwebtoken');

process.env.JWT_SECRET = 'test-secret-requests-suite-32chars!!';
process.env.NODE_ENV = 'test';

const memoryUsers = require('../src/store/memoryUsers');
memoryUsers.enabled = true;
const memoryRequests = require('../src/store/memoryRequests');
memoryRequests.enabled = true;

const { app } = require('../src/server');

describe('Photographer Requests API (Phase 4P)', () => {
  let user1Token, user2Token, user3Token;
  let user1, user2, user3;

  before(async () => {
    user1 = memoryUsers.create({
      username: 'studio_one',
      email: 'user1@example.com',
      phone: '9876543211',
      password: 'dummyhash1',
      studioName: 'Studio One',
      city: 'Hyderabad',
      state: 'Telangana',
      district: 'Hyderabad',
      latitude: 17.3850,
      longitude: 78.4867,
    });

    user2 = memoryUsers.create({
      username: 'drone_pro',
      email: 'user2@example.com',
      phone: '9876543212',
      password: 'dummyhash2',
      studioName: 'Drone Pro Services',
      city: 'Hyderabad',
      state: 'Telangana',
      district: 'Hyderabad',
      latitude: 17.4400,
      longitude: 78.3800,
    });

    user3 = memoryUsers.create({
      username: 'delhi_shooter',
      email: 'user3@example.com',
      phone: '9876543213',
      password: 'dummyhash3',
      studioName: 'Delhi Shooters',
      city: 'New Delhi',
      state: 'Delhi',
      district: 'Central Delhi',
      latitude: 28.6139,
      longitude: 77.2090,
    });

    user1Token = jwt.sign({ id: String(user1.id || user1._id) }, process.env.JWT_SECRET, { algorithm: 'HS256' });
    user2Token = jwt.sign({ id: String(user2.id || user2._id) }, process.env.JWT_SECRET, { algorithm: 'HS256' });
    user3Token = jwt.sign({ id: String(user3.id || user3._id) }, process.env.JWT_SECRET, { algorithm: 'HS256' });
  });

  beforeEach(() => {
    memoryRequests.clear();
  });

  it('rejects unauthenticated requests', async () => {
    const res = await request(app)
      .get('/api/photographer-requests/nearby');
    assert.equal(res.status, 401);
  });

  it('validates required fields when creating a request', async () => {
    const res = await request(app)
      .post('/api/photographer-requests')
      .set('Authorization', `Bearer ${user1Token}`)
      .send({
        title: '',
        description: 'Need equipment',
      });
    assert.equal(res.status, 400);
    assert.match(res.body.message, /title is required/i);
  });

  it('creates a photographer request successfully with structured location', async () => {
    const res = await request(app)
      .post('/api/photographer-requests')
      .set('Authorization', `Bearer ${user1Token}`)
      .send({
        title: 'LED screens and 2 drones for wedding',
        requirements: ['LED Screens', 'Drone Coverage'],
        description: 'Need 2 high power drones and 8x12 LED video wall for reception.',
        eventDate: '2026-12-20',
        eventTime: '6:00 PM - 11:00 PM',
        budget: '₹40,000',
        location: {
          placeId: 'ChIJK-x71...',
          name: 'Taj Falaknuma Palace',
          displayName: 'Taj Falaknuma Palace, Engine Bowli, Falaknuma, Hyderabad',
          city: 'Hyderabad',
          district: 'Hyderabad',
          state: 'Telangana',
          country: 'India',
          latitude: 17.3314,
          longitude: 78.4678,
        },
      });

    assert.equal(res.status, 201);
    assert.equal(res.body.success, true);
    assert.equal(res.body.request.title, 'LED screens and 2 drones for wedding');
    assert.equal(res.body.request.status, 'open');
    assert.equal(res.body.request.location.city, 'Hyderabad');
  });

  it('matches nearby requests using geographic proximity and hierarchy', async () => {
    // User 1 creates request in Hyderabad
    await request(app)
      .post('/api/photographer-requests')
      .set('Authorization', `Bearer ${user1Token}`)
      .send({
        title: 'Hyderabad Pre-wedding Shoot',
        requirements: ['Candid Photography'],
        description: 'Need 1 candid photographer at Golconda Fort.',
        eventDate: '2026-12-25',
        location: {
          name: 'Golconda Fort',
          city: 'Hyderabad',
          district: 'Hyderabad',
          state: 'Telangana',
          latitude: 17.3833,
          longitude: 78.4011,
        },
      });

    // User 2 (in Hyderabad near 17.44, 78.38) searches nearby
    const resNear = await request(app)
      .get('/api/photographer-requests/nearby?lat=17.44&lng=78.38&maxDistanceKm=50')
      .set('Authorization', `Bearer ${user2Token}`);

    assert.equal(resNear.status, 200);
    assert.equal(resNear.body.count, 1);
    assert.equal(resNear.body.requests[0].title, 'Hyderabad Pre-wedding Shoot');
    assert(resNear.body.requests[0].distanceKm !== null);
    assert(resNear.body.requests[0].distanceKm < 15);

    // User 3 (in Delhi ~1200km away) searches within 100km radius
    const resFar = await request(app)
      .get('/api/photographer-requests/nearby?lat=28.6139&lng=77.2090&maxDistanceKm=100')
      .set('Authorization', `Bearer ${user3Token}`);

    assert.equal(resFar.status, 200);
    assert.equal(resFar.body.count, 0); // No match within 100km of Delhi
  });

  it('handles response submission, self-response prevention, and acceptance lifecycle', async () => {
    // 1. User 1 creates request
    const createRes = await request(app)
      .post('/api/photographer-requests')
      .set('Authorization', `Bearer ${user1Token}`)
      .send({
        title: 'Need 2 DJI Drones for Corporate Summit',
        requirements: ['Drone Coverage'],
        description: 'Looking for certified drone pilots with 4K 60fps capability.',
        eventDate: '2026-12-28',
        location: {
          name: 'HICC Novotel',
          city: 'Hyderabad',
          latitude: 17.4722,
          longitude: 78.3728,
        },
      });
    const requestId = createRes.body.request.id || createRes.body.request._id;

    // 2. User 1 cannot respond to their own request
    const selfRes = await request(app)
      .post(`/api/photographer-requests/${requestId}/responses`)
      .set('Authorization', `Bearer ${user1Token}`)
      .send({
        availability: 'I am free',
      });
    assert.equal(selfRes.status, 400);
    assert.match(selfRes.body.message, /cannot submit a response to your own request/i);

    // 3. User 2 submits response
    const respRes = await request(app)
      .post(`/api/photographer-requests/${requestId}/responses`)
      .set('Authorization', `Bearer ${user2Token}`)
      .send({
        availability: 'Confirmed available on 2026-12-28',
        equipment: '2x DJI Mavic 3 Pro Cine with RC Pro',
        services: 'Dual operator aerial coverage',
        priceQuote: '₹35,000',
        notes: 'Includes DGCA certified pilots and insurance.',
      });
    assert.equal(respRes.status, 201);
    assert.equal(respRes.body.response.availability, 'Confirmed available on 2026-12-28');
    const responseId = respRes.body.response._id || respRes.body.response.id;

    // 4. Duplicate response is rejected
    const dupRes = await request(app)
      .post(`/api/photographer-requests/${requestId}/responses`)
      .set('Authorization', `Bearer ${user2Token}`)
      .send({ availability: 'Second attempt' });
    assert.equal(dupRes.status, 400);
    assert.match(dupRes.body.message, /already submitted/i);

    // 5. User 1 (requester) inspects request and responses
    const viewRes = await request(app)
      .get(`/api/photographer-requests/${requestId}`)
      .set('Authorization', `Bearer ${user1Token}`);
    assert.equal(viewRes.status, 200);
    assert.equal(viewRes.body.request.responses.length, 1);
    assert.equal(viewRes.body.request.status, 'responses');

    // 6. Non-requester (User 3) sees sanitized view without private quotes of other photographers
    const otherViewRes = await request(app)
      .get(`/api/photographer-requests/${requestId}`)
      .set('Authorization', `Bearer ${user3Token}`);
    assert.equal(otherViewRes.status, 200);
    assert.equal(otherViewRes.body.request.responses, undefined);
    assert.equal(otherViewRes.body.request.responsesCount, 1);

    // 7. Non-requester cannot accept response
    const badAccept = await request(app)
      .post(`/api/photographer-requests/${requestId}/accept/${responseId}`)
      .set('Authorization', `Bearer ${user3Token}`);
    assert.equal(badAccept.status, 403);

    // 8. Requester accepts User 2's response
    const acceptRes = await request(app)
      .post(`/api/photographer-requests/${requestId}/accept/${responseId}`)
      .set('Authorization', `Bearer ${user1Token}`);
    assert.equal(acceptRes.status, 200);
    assert.equal(acceptRes.body.request.status, 'accepted');
    assert.equal(acceptRes.body.request.acceptedResponseId, responseId);
  });

  it('supports closing and cancelling requests', async () => {
    const createRes = await request(app)
      .post('/api/photographer-requests')
      .set('Authorization', `Bearer ${user1Token}`)
      .send({
        title: 'Studio Lighting Needed',
        description: 'Need Godox lighting setup.',
        eventDate: '2026-12-18',
        location: {
          name: 'Banjara Hills Studio',
          latitude: 17.4156,
          longitude: 78.4357,
        },
      });
    const requestId = createRes.body.request.id || createRes.body.request._id;

    const closeRes = await request(app)
      .patch(`/api/photographer-requests/${requestId}/status`)
      .set('Authorization', `Bearer ${user1Token}`)
      .send({ status: 'closed' });

    assert.equal(closeRes.status, 200);
    assert.equal(closeRes.body.request.status, 'closed');
  });

  it('supports modifying and deleting requests by owner', async () => {
    // 1. Create a request
    const createRes = await request(app)
      .post('/api/photographer-requests')
      .set('Authorization', `Bearer ${user1Token}`)
      .send({
        title: 'Original Title',
        description: 'Original description of shoot.',
        eventDate: '2026-12-20',
        location: {
          name: 'Jubilee Hills',
          latitude: 17.4319,
          longitude: 78.4073,
        },
      });
    assert.equal(createRes.status, 201);
    const requestId = createRes.body.request.id || createRes.body.request._id;

    // 2. Non-owner cannot update
    const badUpdate = await request(app)
      .put(`/api/photographer-requests/${requestId}`)
      .set('Authorization', `Bearer ${user2Token}`)
      .send({ title: 'Hacked Title' });
    assert.equal(badUpdate.status, 403);

    // 3. Owner can update
    const updateRes = await request(app)
      .put(`/api/photographer-requests/${requestId}`)
      .set('Authorization', `Bearer ${user1Token}`)
      .send({
        title: 'Modified Title',
        description: 'Updated shoot details.',
        budget: '25000',
        requirements: ['Drone Operator', 'LED Screens'],
      });
    assert.equal(updateRes.status, 200);
    assert.equal(updateRes.body.request.title, 'Modified Title');
    assert.equal(updateRes.body.request.budget, '25000');
    assert.deepEqual(updateRes.body.request.requirements, ['Drone Operator', 'LED Screens']);

    // 4. Non-owner cannot delete
    const badDelete = await request(app)
      .delete(`/api/photographer-requests/${requestId}`)
      .set('Authorization', `Bearer ${user2Token}`);
    assert.equal(badDelete.status, 403);

    // 5. Owner can delete
    const deleteRes = await request(app)
      .delete(`/api/photographer-requests/${requestId}`)
      .set('Authorization', `Bearer ${user1Token}`);
    assert.equal(deleteRes.status, 200);
    assert.equal(deleteRes.body.success, true);

    // 6. Verify request is gone
    const fetchRes = await request(app)
      .get(`/api/photographer-requests/${requestId}`)
      .set('Authorization', `Bearer ${user1Token}`);
    assert.equal(fetchRes.status, 404);
  });
});
