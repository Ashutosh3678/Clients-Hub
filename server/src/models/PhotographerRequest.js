const mongoose = require('mongoose');

const requestLocationSchema = new mongoose.Schema(
  {
    placeId: { type: String, default: '' },
    name: { type: String, required: true, trim: true },
    displayName: { type: String, default: '', trim: true },
    city: { type: String, default: '', trim: true },
    district: { type: String, default: '', trim: true },
    state: { type: String, default: '', trim: true },
    country: { type: String, default: 'India', trim: true },
    latitude: { type: Number, required: true },
    longitude: { type: Number, required: true },
  },
  { _id: false }
);

const photographerResponseSchema = new mongoose.Schema(
  {
    photographerId: { type: String, required: true, index: true },
    photographerUsername: { type: String, required: true },
    photographerStudioName: { type: String, default: '' },
    photographerCity: { type: String, default: '' },
    photographerPhone: { type: String, default: '' },
    availability: { type: String, required: true, trim: true },
    equipment: { type: String, default: '', trim: true },
    services: { type: String, default: '', trim: true },
    priceQuote: { type: String, default: '', trim: true },
    notes: { type: String, default: '', trim: true },
    status: {
      type: String,
      enum: ['submitted', 'accepted', 'declined'],
      default: 'submitted',
    },
    createdAt: { type: Date, default: Date.now },
  },
  { timestamps: true }
);

const photographerRequestSchema = new mongoose.Schema(
  {
    requesterId: { type: String, required: true, index: true },
    requesterUsername: { type: String, required: true },
    requesterStudioName: { type: String, default: '' },
    title: { type: String, required: true, trim: true, maxlength: 150 },
    requirements: { type: [String], default: [] },
    description: { type: String, required: true, trim: true, maxlength: 2000 },
    eventDate: { type: String, required: true, trim: true },
    eventTime: { type: String, default: '', trim: true },
    budget: { type: String, default: '', trim: true },
    location: { type: requestLocationSchema, required: true },
    status: {
      type: String,
      enum: ['open', 'responses', 'accepted', 'closed', 'cancelled'],
      default: 'open',
      index: true,
    },
    acceptedResponseId: { type: String, default: null },
    acceptedPhotographerId: { type: String, default: null },
    responses: { type: [photographerResponseSchema], default: [] },
  },
  { timestamps: true }
);

photographerRequestSchema.index({ 'location.latitude': 1, 'location.longitude': 1 });
photographerRequestSchema.index({ 'location.city': 1 });
photographerRequestSchema.index({ 'location.state': 1 });
photographerRequestSchema.index({ createdAt: -1 });

module.exports = mongoose.model('PhotographerRequest', photographerRequestSchema);
