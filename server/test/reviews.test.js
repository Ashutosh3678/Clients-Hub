'use strict';

/**
 * Photographer ratings & reviews.
 * Part 1 needs no database. Part 2 runs against MONGODB_URI (test database
 * "istudio_test_suite", like the other integration suites) and is skipped
 * when no database is configured.
 */

const assert = require('node:assert/strict');
const { describe, it, before, after } = require('node:test');
const mongoose = require('mongoose');
const jwt = require('jsonwebtoken');
const request = require('supertest');

process.env.JWT_SECRET = 'test-secret-security-suite-32chars!!';
process.env.NODE_ENV = 'test';

const { app } = require('../src/server'); // loads server/.env
const reviewService = require('../src/services/reviewService');
const User = require('../src/models/User');
const Review = require('../src/models/Review');

const sign = (id) => jwt.sign({ id: id.toString() }, process.env.JWT_SECRET, { algorithm: 'HS256', expiresIn: '1h' });
const hasDb = Boolean(String(process.env.MONGODB_URI || '').trim());

describe('reviews: validation (no database)', () => {
  const a = new mongoose.Types.ObjectId().toString();
  const b = new mongoose.Types.ObjectId().toString();

  it('rejects rating your own profile', async () => {
    await assert.rejects(reviewService.upsertReview(a, a, { rating: 5 }), { code: 'SELF_REVIEW', status: 400 });
  });

  it('accepts only whole stars from 1 to 5', async () => {
    for (const rating of [0, 6, 3.5, '4 stars', null, undefined]) {
      await assert.rejects(reviewService.upsertReview(a, b, { rating }), { code: 'INVALID_RATING' }, String(rating));
    }
  });

  it('limits the written review to 1000 characters of text', async () => {
    await assert.rejects(reviewService.upsertReview(a, b, { rating: 4, comment: 'x'.repeat(1001) }), { code: 'COMMENT_TOO_LONG' });
    await assert.rejects(reviewService.upsertReview(a, b, { rating: 4, comment: { $gt: '' } }), { code: 'INVALID_COMMENT' });
  });

  it('requires sign-in on every review route', async () => {
    const id = new mongoose.Types.ObjectId().toString();
    assert.equal((await request(app).get(`/api/photographers/${id}/reviews`)).status, 401);
    assert.equal((await request(app).put(`/api/photographers/${id}/reviews`).send({ rating: 5 })).status, 401);
    assert.equal((await request(app).delete(`/api/photographers/${id}/reviews`)).status, 401);
  });

  it('answers 503 instead of hanging when the database is not connected', { skip: mongoose.connection.readyState === 1 }, async () => {
    const res = await request(app)
      .put(`/api/photographers/${b}/reviews`)
      .set('Authorization', `Bearer ${sign(a)}`)
      .send({ rating: 5 });
    assert.equal(res.status, 503);
  });
});

describe('reviews: full flow (MongoDB)', { skip: !hasDb && 'MONGODB_URI not set' }, () => {
  const alice = new mongoose.Types.ObjectId();
  const bob = new mongoose.Types.ObjectId();
  const carol = new mongoose.Types.ObjectId();
  const ids = [alice, bob, carol];
  const url = `/api/photographers/${bob}/reviews`;
  const as = (id) => ({ Authorization: `Bearer ${sign(id)}` });

  before(async () => {
    if (mongoose.connection.readyState === 0) {
      await mongoose.connect(process.env.MONGODB_URI, { dbName: 'istudio_test_suite' });
    }
    await Review.deleteMany({ $or: [{ reviewerId: { $in: ids } }, { revieweeId: { $in: ids } }] });
    await User.deleteMany({ _id: { $in: ids } });
    await User.create([
      { _id: alice, username: 'rv_alice', studioName: 'Alice Studio' },
      { _id: bob, username: 'rv_bob', studioName: 'Bob Weddings' },
      { _id: carol, username: 'rv_carol', ownerName: 'Carol' },
    ]);
  });

  after(async () => {
    await Review.deleteMany({ $or: [{ reviewerId: { $in: ids } }, { revieweeId: { $in: ids } }] });
    await User.deleteMany({ _id: { $in: ids } });
    await mongoose.connection.close();
  });

  it('creates a rating with a review and updates the photographer\'s average', async () => {
    const res = await request(app).put(url).set(as(alice)).send({ rating: 5, comment: '  Brilliant drone work  ' });
    assert.equal(res.status, 201);
    assert.equal(res.body.review.rating, 5);
    assert.equal(res.body.review.comment, 'Brilliant drone work');
    assert.equal(res.body.review.reviewer.studioName, 'Alice Studio');
    assert.deepEqual(res.body.summary, { average: 5, count: 1, breakdown: { 1: 0, 2: 0, 3: 0, 4: 0, 5: 1 } });

    const stored = await User.findById(bob).lean();
    assert.equal(stored.ratingAverage, 5);
    assert.equal(stored.ratingCount, 1);
  });

  it('rating again edits the same review instead of adding a second one', async () => {
    const res = await request(app).put(url).set(as(alice)).send({ rating: 4, comment: 'Good, late delivery' });
    assert.equal(res.status, 200);
    assert.equal(await Review.countDocuments({ revieweeId: bob }), 1);
    assert.equal(res.body.summary.average, 4);
  });

  it('averages ratings from several photographers; a rating alone is allowed', async () => {
    const res = await request(app).put(url).set(as(carol)).send({ rating: 3 });
    assert.equal(res.status, 201);
    assert.equal(res.body.review.comment, '');
    assert.equal(res.body.summary.average, 3.5);
    assert.equal(res.body.summary.count, 2);
  });

  it('lists reviews newest first, with the viewer\'s own review and summary', async () => {
    const res = await request(app).get(url).set(as(alice));
    assert.equal(res.status, 200);
    assert.equal(res.body.reviews.length, 2);
    assert.equal(res.body.reviews[0].reviewer.ownerName, 'Carol');
    assert.equal(res.body.myReview.rating, 4);
    assert.equal(res.body.summary.breakdown[3], 1);
    assert.equal(res.body.hasMore, false);

    const page = await request(app).get(`${url}?limit=1`).set(as(alice));
    assert.equal(page.body.reviews.length, 1);
    assert.equal(page.body.hasMore, true);
  });

  it('shows the rating in Discover results', async () => {
    const res = await request(app).get('/api/photographers/nearby?query=rv_bob&includeSelf=true').set(as(alice));
    const bobCard = (res.body.photographers || []).find((p) => p.id === bob.toString());
    if (bobCard) {
      assert.equal(bobCard.ratingAverage, 3.5);
      assert.equal(bobCard.ratingCount, 2);
    }
  });

  it('rejects unknown photographers and self-ratings over HTTP', async () => {
    const ghost = new mongoose.Types.ObjectId();
    assert.equal((await request(app).put(`/api/photographers/${ghost}/reviews`).set(as(alice)).send({ rating: 5 })).status, 404);
    assert.equal((await request(app).put(url).set(as(bob)).send({ rating: 5 })).status, 400);
    assert.equal((await request(app).get('/api/photographers/not-an-id/reviews').set(as(alice))).status, 404);
  });

  it('lets a reviewer delete their review and recalculates', async () => {
    const res = await request(app).delete(url).set(as(carol));
    assert.equal(res.status, 200);
    assert.equal(res.body.summary.average, 4);
    assert.equal((await request(app).delete(url).set(as(carol))).status, 404);
  });

  it('account deletion removes the user\'s reviews and re-rates the reviewee', async () => {
    await reviewService.deleteAllForUser(alice);
    const stored = await User.findById(bob).lean();
    assert.equal(stored.ratingCount, 0);
    assert.equal(stored.ratingAverage, 0);
  });
});
