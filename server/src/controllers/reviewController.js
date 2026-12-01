'use strict';

const mongoose = require('mongoose');
const reviewService = require('../services/reviewService');
const logger = require('../config/logger');

function databaseReady(res) {
  if (mongoose.connection.readyState === 1) return true;
  res.status(503).json({ success: false, message: 'Ratings need the database, which is not connected.' });
  return false;
}

function handle(fn) {
  return async (req, res) => {
    if (!databaseReady(res)) return undefined;
    try {
      return await fn(req, res);
    } catch (error) {
      if (error instanceof reviewService.ReviewError) {
        return res.status(error.status).json({ success: false, message: error.message, code: error.code });
      }
      logger.error('Review request failed', logger.fromRequest(req, error));
      return res.status(500).json({ success: false, message: 'Unable to process the rating right now.' });
    }
  };
}

/** GET /api/photographers/:userId/reviews?limit=&before= */
const listReviews = handle(async (req, res) => {
  const result = await reviewService.listReviews(req.params.userId, req.userId, {
    limit: req.query.limit,
    before: req.query.before,
  });
  return res.json({ success: true, ...result });
});

/** PUT /api/photographers/:userId/reviews  { rating: 1-5, comment?: string } */
const upsertReview = handle(async (req, res) => {
  const { review, summary, created } = await reviewService.upsertReview(req.userId, req.params.userId, {
    rating: req.body?.rating,
    comment: req.body?.comment,
  });
  return res.status(created ? 201 : 200).json({ success: true, review, summary });
});

/** DELETE /api/photographers/:userId/reviews */
const deleteReview = handle(async (req, res) => {
  const { deleted, summary } = await reviewService.deleteReview(req.userId, req.params.userId);
  if (!deleted) return res.status(404).json({ success: false, message: 'You have not rated this photographer.' });
  return res.json({ success: true, summary });
});

module.exports = { listReviews, upsertReview, deleteReview };
