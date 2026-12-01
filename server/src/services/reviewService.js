'use strict';

const mongoose = require('mongoose');
const Review = require('../models/Review');
const User = require('../models/User');

const COMMENT_MAX = 1000;
const PAGE_MAX = 50;

class ReviewError extends Error {
  constructor(status, message, code) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

function objectId(id) {
  return mongoose.Types.ObjectId.isValid(String(id || '')) ? new mongoose.Types.ObjectId(String(id)) : null;
}

function emptyBreakdown() {
  return { 1: 0, 2: 0, 3: 0, 4: 0, 5: 0 };
}

/**
 * Recomputes a photographer's rating from their reviews and stores the
 * average/count on their profile (used by Discover listings).
 */
async function recomputeSummary(revieweeId) {
  const id = objectId(revieweeId);
  if (!id) return { average: 0, count: 0, breakdown: emptyBreakdown() };
  const summary = await summaryFor(id);
  await User.updateOne(
    { _id: id },
    { $set: { ratingAverage: summary.average, ratingCount: summary.count } },
  );
  return summary;
}

/** Average (2 decimals), count and per-star counts for a photographer. */
async function summaryFor(revieweeId) {
  const id = objectId(revieweeId);
  const rows = await Review.aggregate([
    { $match: { revieweeId: id } },
    { $group: { _id: '$rating', count: { $sum: 1 } } },
  ]);
  const breakdown = emptyBreakdown();
  let count = 0;
  let total = 0;
  for (const row of rows) {
    breakdown[row._id] = row.count;
    count += row.count;
    total += row._id * row.count;
  }
  return { average: count ? Math.round((total / count) * 100) / 100 : 0, count, breakdown };
}

function toPublic(review, reviewer) {
  const r = reviewer || {};
  return {
    id: review._id.toString(),
    rating: review.rating,
    comment: review.comment || '',
    createdAt: review.createdAt,
    updatedAt: review.updatedAt,
    edited: Boolean(review.updatedAt && review.createdAt && review.updatedAt - review.createdAt > 1000),
    reviewer: {
      id: (r._id || review.reviewerId).toString(),
      username: r.username || '',
      studioName: r.studioName || '',
      ownerName: r.ownerName || r.username || '',
      logoUrl: r.logoUrl || '',
    },
  };
}

async function requireReviewee(revieweeId) {
  const id = objectId(revieweeId);
  if (!id) throw new ReviewError(404, 'Photographer not found.', 'NOT_FOUND');
  const exists = await User.exists({ _id: id });
  if (!exists) throw new ReviewError(404, 'Photographer not found.', 'NOT_FOUND');
  return id;
}

/** Lists a photographer's reviews (newest first) with the rating summary. */
async function listReviews(revieweeId, viewerId, { limit = 20, before } = {}) {
  const id = await requireReviewee(revieweeId);
  const pageSize = Math.min(Math.max(Number(limit) || 20, 1), PAGE_MAX);

  const query = { revieweeId: id };
  const cursor = before ? new Date(before) : null;
  if (cursor && !Number.isNaN(cursor.getTime())) query.updatedAt = { $lt: cursor };

  const [reviews, summary, mine] = await Promise.all([
    Review.find(query).sort({ updatedAt: -1, _id: -1 }).limit(pageSize + 1).lean(),
    summaryFor(id),
    objectId(viewerId) ? Review.findOne({ revieweeId: id, reviewerId: objectId(viewerId) }).lean() : null,
  ]);

  const page = reviews.slice(0, pageSize);
  const reviewerIds = [...new Set(page.map((r) => r.reviewerId.toString()))];
  if (mine) reviewerIds.push(mine.reviewerId.toString());
  const reviewers = await User.find({ _id: { $in: reviewerIds } })
    .select('username studioName ownerName logoUrl')
    .lean();
  const byId = new Map(reviewers.map((u) => [u._id.toString(), u]));

  return {
    summary,
    reviews: page.map((r) => toPublic(r, byId.get(r.reviewerId.toString()))),
    myReview: mine ? toPublic(mine, byId.get(mine.reviewerId.toString())) : null,
    hasMore: reviews.length > pageSize,
  };
}

/** Creates or updates the caller's review of a photographer. */
async function upsertReview(reviewerId, revieweeId, { rating, comment }) {
  if (String(reviewerId) === String(revieweeId)) {
    throw new ReviewError(400, 'You cannot rate your own profile.', 'SELF_REVIEW');
  }
  const stars = Number(rating);
  if (!Number.isInteger(stars) || stars < 1 || stars > 5) {
    throw new ReviewError(400, 'Choose a rating from 1 to 5 stars.', 'INVALID_RATING');
  }
  if (comment !== undefined && comment !== null && typeof comment !== 'string') {
    throw new ReviewError(400, 'Review must be text.', 'INVALID_COMMENT');
  }
  const text = String(comment || '').trim();
  if (text.length > COMMENT_MAX) {
    throw new ReviewError(400, `Review can be up to ${COMMENT_MAX} characters.`, 'COMMENT_TOO_LONG');
  }

  const id = await requireReviewee(revieweeId);
  const reviewer = objectId(reviewerId);
  const existing = await Review.findOne({ reviewerId: reviewer, revieweeId: id }).select('_id').lean();

  const review = await Review.findOneAndUpdate(
    { reviewerId: reviewer, revieweeId: id },
    { $set: { rating: stars, comment: text } },
    { new: true, upsert: true, runValidators: true, setDefaultsOnInsert: true },
  ).lean();

  const summary = await recomputeSummary(id);
  const reviewerDoc = await User.findById(reviewer).select('username studioName ownerName logoUrl').lean();
  return { review: toPublic(review, reviewerDoc), summary, created: !existing };
}

/** Deletes the caller's review of a photographer (no-op if none). */
async function deleteReview(reviewerId, revieweeId) {
  const id = await requireReviewee(revieweeId);
  const result = await Review.deleteOne({ reviewerId: objectId(reviewerId), revieweeId: id });
  const summary = await recomputeSummary(id);
  return { deleted: result.deletedCount === 1, summary };
}

/**
 * Account deletion: removes reviews written by and about the user, and
 * refreshes the ratings of everyone they had reviewed.
 */
async function deleteAllForUser(userId) {
  const id = objectId(userId);
  if (!id) return;
  const written = await Review.find({ reviewerId: id }).select('revieweeId').lean();
  await Review.deleteMany({ $or: [{ reviewerId: id }, { revieweeId: id }] });
  const affected = [...new Set(written.map((r) => r.revieweeId.toString()))];
  await Promise.all(affected.map((revieweeId) => recomputeSummary(revieweeId)));
}

module.exports = {
  ReviewError,
  listReviews,
  upsertReview,
  deleteReview,
  deleteAllForUser,
  recomputeSummary,
};
