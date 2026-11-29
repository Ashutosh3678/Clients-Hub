'use strict';

/**
 * Phase 4P: In-memory store for photographer requests.
 * Used during test suites and when MongoDB is disabled.
 */
class MemoryRequestsStore {
  constructor() {
    this.enabled = false;
    this._requests = new Map();
    this._idCounter = 1;
  }

  clear() {
    this._requests.clear();
    this._idCounter = 1;
  }

  create(data) {
    const id = `req_${this._idCounter++}`;
    const now = new Date();
    const doc = {
      _id: id,
      id,
      requesterId: String(data.requesterId),
      requesterUsername: String(data.requesterUsername || ''),
      requesterStudioName: String(data.requesterStudioName || ''),
      title: String(data.title || '').trim(),
      requirements: Array.isArray(data.requirements) ? data.requirements : [],
      description: String(data.description || '').trim(),
      eventDate: String(data.eventDate || ''),
      eventTime: String(data.eventTime || ''),
      budget: String(data.budget || ''),
      location: {
        placeId: String(data.location?.placeId || ''),
        name: String(data.location?.name || '').trim(),
        displayName: String(data.location?.displayName || '').trim(),
        city: String(data.location?.city || '').trim(),
        district: String(data.location?.district || '').trim(),
        state: String(data.location?.state || '').trim(),
        country: String(data.location?.country || 'India').trim(),
        latitude: Number(data.location?.latitude || 0),
        longitude: Number(data.location?.longitude || 0),
      },
      status: 'open',
      acceptedResponseId: null,
      acceptedPhotographerId: null,
      responses: [],
      createdAt: now,
      updatedAt: now,
      toObject() {
        const copy = { ...this };
        delete copy.toObject;
        delete copy.toJSON;
        return copy;
      },
    };
    this._requests.set(id, doc);
    return doc;
  }

  findById(id) {
    return this._requests.get(String(id)) || null;
  }

  findByRequester(requesterId) {
    const list = [];
    for (const req of this._requests.values()) {
      if (req.requesterId === String(requesterId)) {
        list.push(req);
      }
    }
    list.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
    return list;
  }

  getAllOpen() {
    const list = [];
    for (const req of this._requests.values()) {
      if (req.status === 'open' || req.status === 'responses') {
        list.push(req);
      }
    }
    list.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
    return list;
  }

  update(id, updates) {
    const req = this.findById(id);
    if (!req) return null;
    Object.assign(req, updates, { updatedAt: new Date() });
    return req;
  }

  addResponse(requestId, responseData) {
    const req = this.findById(requestId);
    if (!req) return null;

    const respId = `resp_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`;
    const response = {
      _id: respId,
      id: respId,
      photographerId: String(responseData.photographerId),
      photographerUsername: String(responseData.photographerUsername || ''),
      photographerStudioName: String(responseData.photographerStudioName || ''),
      photographerCity: String(responseData.photographerCity || ''),
      photographerPhone: String(responseData.photographerPhone || ''),
      availability: String(responseData.availability || '').trim(),
      equipment: String(responseData.equipment || '').trim(),
      services: String(responseData.services || '').trim(),
      priceQuote: String(responseData.priceQuote || '').trim(),
      notes: String(responseData.notes || '').trim(),
      status: 'submitted',
      createdAt: new Date(),
    };

    req.responses.push(response);
    if (req.status === 'open') {
      req.status = 'responses';
    }
    req.updatedAt = new Date();
    return response;
  }

  delete(id) {
    return this._requests.delete(String(id));
  }
}

module.exports = new MemoryRequestsStore();
