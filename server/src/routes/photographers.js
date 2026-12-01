const express = require('express');
const { rateLimit } = require('express-rate-limit');
const { requireAuth } = require('../middleware/auth');
const {
  searchNearbyPhotographers,
  photographersNearMe,
  reportPhotographer,
} = require('../controllers/photographerController');
const { listReviews, upsertReview, deleteReview } = require('../controllers/reviewController');

const router = express.Router();
router.use(requireAuth);

// Rating writes: generous for normal use, blocks scripted rating floods.
const reviewWriteLimit = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 30,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  keyGenerator: (req) => req.userId,
  message: { success: false, message: 'Too many ratings in a short time. Please try again later.' },
});

router.get('/near-me', photographersNearMe);
router.get('/nearby', searchNearbyPhotographers);
router.get('/search', searchNearbyPhotographers);
router.get('/', searchNearbyPhotographers);
router.post('/:username/report', reportPhotographer);

router.get('/:userId/reviews', listReviews);
router.put('/:userId/reviews', reviewWriteLimit, upsertReview);
router.delete('/:userId/reviews', reviewWriteLimit, deleteReview);

module.exports = router;
