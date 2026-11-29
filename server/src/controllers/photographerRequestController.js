'use strict';

const photographerRequestRepo = require('../repositories/photographerRequestRepository');
const userRepository = require('../repositories/userRepository');
const Conversation = require('../models/Conversation');
const mongoose = require('mongoose');
const logger = require('../config/logger');

async function createRequest(req, res) {
  try {
    const userId = req.userId;
    const {
      title,
      requirements,
      description,
      eventDate,
      eventTime,
      budget,
      location,
    } = req.body;

    if (!title || !title.trim()) {
      return res.status(400).json({ success: false, message: 'Request title is required.' });
    }
    if (!description || !description.trim()) {
      return res.status(400).json({ success: false, message: 'Request description is required.' });
    }
    if (!eventDate || !eventDate.trim()) {
      return res.status(400).json({ success: false, message: 'Event date is required.' });
    }
    if (!location || typeof location !== 'object') {
      return res.status(400).json({ success: false, message: 'Valid location object is required.' });
    }
    if (!location.name || !location.name.trim()) {
      return res.status(400).json({ success: false, message: 'Location name is required.' });
    }
    if (
      location.latitude === undefined ||
      location.longitude === undefined ||
      isNaN(Number(location.latitude)) ||
      isNaN(Number(location.longitude))
    ) {
      return res.status(400).json({ success: false, message: 'Location coordinates (latitude and longitude) are required.' });
    }

    const user = await userRepository.findById(userId);
    const requesterUsername = user?.username || 'photographer';
    const requesterStudioName = user?.studioName || '';

    const reqDoc = await photographerRequestRepo.createRequest({
      requesterId: userId,
      requesterUsername,
      requesterStudioName,
      title: title.trim(),
      requirements: Array.isArray(requirements) ? requirements.map((r) => String(r).trim()).filter(Boolean) : [],
      description: description.trim(),
      eventDate: eventDate.trim(),
      eventTime: (eventTime || '').trim(),
      budget: (budget || '').trim(),
      location: {
        placeId: String(location.placeId || ''),
        name: location.name.trim(),
        displayName: (location.displayName || location.name).trim(),
        city: (location.city || '').trim(),
        district: (location.district || '').trim(),
        state: (location.state || '').trim(),
        country: (location.country || 'India').trim(),
        latitude: Number(location.latitude),
        longitude: Number(location.longitude),
      },
    });

    // Discover photographers located in or near the requested location
    let matchingPhotographers = [];
    try {
      matchingPhotographers = await userRepository.findNearbyPhotographersForRequest({
        excludeUserId: userId,
        latitude: Number(location.latitude),
        longitude: Number(location.longitude),
        city: (location.city || '').trim(),
        district: (location.district || '').trim(),
        state: (location.state || '').trim(),
        name: location.name.trim(),
        displayName: (location.displayName || location.name).trim(),
        maxDistanceKm: 100,
      });

      // Ensure conversation records exist in MongoDB if database is connected
      if (mongoose.connection && mongoose.connection.readyState === 1) {
        for (const p of matchingPhotographers) {
          try {
            await Conversation.findOrCreateDirectConversation(userId, p.id);
          } catch (_) {}
        }
      }
    } catch (matchErr) {
      logger.warn('Could not query matching photographers for request broadcast', {
        error: matchErr.message,
      });
    }

    return res.status(201).json({
      success: true,
      message: 'Photographer request created successfully.',
      request: reqDoc,
      matchingPhotographers,
    });
  } catch (error) {
    logger.error('Failed to create photographer request', { error: error.message });
    return res.status(500).json({ success: false, message: 'Unable to create photographer request.' });
  }
}

async function getNearbyRequests(req, res) {
  try {
    const lat = req.query.lat || req.query.latitude;
    const lng = req.query.lng || req.query.longitude;
    const city = req.query.city;
    const district = req.query.district;
    const state = req.query.state;
    const maxDistanceKm = Number(req.query.maxDistanceKm) || 100;
    const requirementsParam = req.query.requirements || req.query.requirement;
    let requirements = [];
    if (typeof requirementsParam === 'string' && requirementsParam.trim()) {
      requirements = requirementsParam.split(',').map((r) => r.trim()).filter(Boolean);
    }

    const requests = await photographerRequestRepo.findNearbyRequests({
      lat,
      lng,
      city,
      district,
      state,
      maxDistanceKm,
      requirements,
      callerId: req.userId,
    });

    return res.json({
      success: true,
      count: requests.length,
      requests,
    });
  } catch (error) {
    logger.error('Failed to fetch nearby photographer requests', { error: error.message });
    return res.status(500).json({ success: false, message: 'Unable to fetch requests.' });
  }
}

async function getMyRequests(req, res) {
  try {
    const userId = req.userId;
    const requests = await photographerRequestRepo.findByRequester(userId);
    return res.json({
      success: true,
      count: requests.length,
      requests,
    });
  } catch (error) {
    logger.error('Failed to fetch user photographer requests', { error: error.message });
    return res.status(500).json({ success: false, message: 'Unable to fetch your requests.' });
  }
}

async function getRequestById(req, res) {
  try {
    const { id } = req.params;
    const request = await photographerRequestRepo.findById(id);
    if (!request) {
      return res.status(404).json({ success: false, message: 'Request not found.' });
    }

    const reqObj = typeof request.toObject === 'function' ? request.toObject() : request;
    const isOwner = String(reqObj.requesterId) === String(req.userId);

    if (!isOwner) {
      // Non-owners see sanitized view: count of responses, but not other photographers' private quotes
      const myResponse = (reqObj.responses || []).find((r) => String(r.photographerId) === String(req.userId));
      return res.json({
        success: true,
        request: {
          ...reqObj,
          responsesCount: (reqObj.responses || []).length,
          myResponse: myResponse || null,
          responses: undefined,
        },
      });
    }

    return res.json({
      success: true,
      request: reqObj,
    });
  } catch (error) {
    logger.error('Failed to fetch request by id', { error: error.message });
    return res.status(500).json({ success: false, message: 'Unable to fetch request details.' });
  }
}

async function updateRequestStatus(req, res) {
  try {
    const { id } = req.params;
    const { status } = req.body;
    const allowed = ['open', 'closed', 'cancelled'];
    if (!allowed.includes(status)) {
      return res.status(400).json({ success: false, message: `Status must be one of: ${allowed.join(', ')}` });
    }

    const request = await photographerRequestRepo.findById(id);
    if (!request) {
      return res.status(404).json({ success: false, message: 'Request not found.' });
    }

    if (String(request.requesterId) !== String(req.userId)) {
      return res.status(403).json({ success: false, message: 'Only the request creator can change its status.' });
    }

    const updated = await photographerRequestRepo.updateStatus(id, status);
    return res.json({
      success: true,
      message: `Request status updated to ${status}.`,
      request: updated,
    });
  } catch (error) {
    logger.error('Failed to update request status', { error: error.message });
    return res.status(500).json({ success: false, message: 'Unable to update request status.' });
  }
}

async function submitResponse(req, res) {
  try {
    const { id } = req.params;
    const userId = req.userId;
    const { availability, equipment, services, priceQuote, notes } = req.body;

    if (!availability || !availability.trim()) {
      return res.status(400).json({ success: false, message: 'Availability statement is required.' });
    }

    const request = await photographerRequestRepo.findById(id);
    if (!request) {
      return res.status(404).json({ success: false, message: 'Request not found.' });
    }

    if (request.status !== 'open' && request.status !== 'responses') {
      return res.status(400).json({ success: false, message: 'This request is no longer accepting responses.' });
    }

    if (String(request.requesterId) === String(userId)) {
      return res.status(400).json({ success: false, message: 'You cannot submit a response to your own request.' });
    }

    const existing = (request.responses || []).find((r) => String(r.photographerId) === String(userId));
    if (existing) {
      return res.status(400).json({ success: false, message: 'You have already submitted a response to this request.' });
    }

    const user = await userRepository.findById(userId);
    const photographerUsername = user?.username || 'photographer';
    const photographerStudioName = user?.studioName || '';
    const photographerCity = user?.city || '';
    const photographerPhone = user?.phone || '';

    const response = await photographerRequestRepo.addResponse(id, {
      photographerId: userId,
      photographerUsername,
      photographerStudioName,
      photographerCity,
      photographerPhone,
      availability: availability.trim(),
      equipment: (equipment || '').trim(),
      services: (services || '').trim(),
      priceQuote: (priceQuote || '').trim(),
      notes: (notes || '').trim(),
    });

    return res.status(201).json({
      success: true,
      message: 'Response submitted successfully.',
      response,
    });
  } catch (error) {
    logger.error('Failed to submit response', { error: error.message });
    return res.status(500).json({ success: false, message: 'Unable to submit response.' });
  }
}

async function acceptResponse(req, res) {
  try {
    const { id, responseId } = req.params;
    const request = await photographerRequestRepo.findById(id);
    if (!request) {
      return res.status(404).json({ success: false, message: 'Request not found.' });
    }

    if (String(request.requesterId) !== String(req.userId)) {
      return res.status(403).json({ success: false, message: 'Only the request creator can accept responses.' });
    }

    if (request.status === 'closed' || request.status === 'cancelled') {
      return res.status(400).json({ success: false, message: 'Cannot accept responses for a closed or cancelled request.' });
    }

    const updated = await photographerRequestRepo.acceptResponse(id, responseId);
    if (!updated) {
      return res.status(404).json({ success: false, message: 'Response not found in this request.' });
    }

    return res.json({
      success: true,
      message: 'Photographer response accepted successfully.',
      request: updated,
    });
  } catch (error) {
    logger.error('Failed to accept photographer response', { error: error.message });
    return res.status(500).json({ success: false, message: 'Unable to accept response.' });
  }
}

async function updateRequest(req, res) {
  try {
    const { id } = req.params;
    const userId = req.userId;
    const request = await photographerRequestRepo.findById(id);
    if (!request) {
      return res.status(404).json({ success: false, message: 'Request not found.' });
    }

    if (String(request.requesterId) !== String(userId)) {
      return res.status(403).json({ success: false, message: 'Only the request creator can edit this request.' });
    }

    const {
      title,
      requirements,
      description,
      eventDate,
      eventTime,
      budget,
      location,
    } = req.body;

    const updates = {};
    if (title && title.trim()) updates.title = title.trim();
    if (description && description.trim()) updates.description = description.trim();
    if (eventDate && eventDate.trim()) updates.eventDate = eventDate.trim();
    if (eventTime !== undefined) updates.eventTime = String(eventTime || '').trim();
    if (budget !== undefined) updates.budget = String(budget || '').trim();
    if (Array.isArray(requirements)) {
      updates.requirements = requirements.map((r) => String(r).trim()).filter(Boolean);
    }
    if (location && typeof location === 'object' && location.name) {
      updates.location = {
        placeId: String(location.placeId || ''),
        name: String(location.name || '').trim(),
        displayName: String(location.displayName || location.name || '').trim(),
        city: String(location.city || '').trim(),
        district: String(location.district || '').trim(),
        state: String(location.state || '').trim(),
        country: String(location.country || 'India').trim(),
        latitude: Number(location.latitude || 0),
        longitude: Number(location.longitude || 0),
      };
    }
    updates.updatedAt = new Date();

    const updated = await photographerRequestRepo.updateRequest(id, updates);
    return res.json({
      success: true,
      message: 'Request updated successfully.',
      request: updated,
    });
  } catch (error) {
    logger.error('Failed to update photographer request', { error: error.message });
    return res.status(500).json({ success: false, message: 'Unable to update photographer request.' });
  }
}

async function deleteRequest(req, res) {
  try {
    const { id } = req.params;
    const userId = req.userId;
    const request = await photographerRequestRepo.findById(id);
    if (!request) {
      return res.status(404).json({ success: false, message: 'Request not found.' });
    }

    if (String(request.requesterId) !== String(userId)) {
      return res.status(403).json({ success: false, message: 'Only the request creator can delete this request.' });
    }

    await photographerRequestRepo.deleteRequest(id);
    return res.json({
      success: true,
      message: 'Request deleted successfully.',
    });
  } catch (error) {
    logger.error('Failed to delete photographer request', { error: error.message });
    return res.status(500).json({ success: false, message: 'Unable to delete photographer request.' });
  }
}

module.exports = {
  createRequest,
  getNearbyRequests,
  getMyRequests,
  getRequestById,
  updateRequest,
  deleteRequest,
  updateRequestStatus,
  submitResponse,
  acceptResponse,
};
