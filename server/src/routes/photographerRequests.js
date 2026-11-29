'use strict';

const express = require('express');
const { rateLimit } = require('express-rate-limit');
const { requireAuth } = require('../middleware/auth');
const {
  createRequest,
  getNearbyRequests,
  getMyRequests,
  getRequestById,
  updateRequest,
  deleteRequest,
  updateRequestStatus,
  submitResponse,
  acceptResponse,
} = require('../controllers/photographerRequestController');

const router = express.Router();

const createRequestLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 25,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: {
    success: false,
    message: 'Too many requests created. Please try again later.',
  },
});

const submitResponseLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 40,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: {
    success: false,
    message: 'Too many responses submitted. Please try again later.',
  },
});

router.use(requireAuth);

router.post('/', createRequestLimiter, createRequest);
router.get('/nearby', getNearbyRequests);
router.get('/my', getMyRequests);
router.get('/:id', getRequestById);
router.put('/:id', updateRequest);
router.delete('/:id', deleteRequest);
router.patch('/:id/status', updateRequestStatus);
router.post('/:id/responses', submitResponseLimiter, submitResponse);
router.post('/:id/accept/:responseId', acceptResponse);

module.exports = router;
