const mongoose = require('mongoose');
const dataSecurity = require('../services/dataSecurity');

const userSchema = new mongoose.Schema(
  {
    username: {
      type: String,
      required: true,
      trim: true,
      minlength: 3,
      maxlength: 24,
      unique: true,
    },
    googleId: {
      type: String,
      default: null,
    },
    appleId: {
      type: String,
      default: null,
    },
    phone: {
      type: String,
      required: false,
      default: '',
      validate: {
        validator: function (v) {
          if (!v) return true;
          return /^\d{10}$/.test(v);
        },
        message: 'Phone number must be a valid 10-digit number',
      },
    },
    password: {
      type: String,
      required: false,
      minlength: 8,
      select: false,
    },
    studioName: { type: String, default: '', trim: true },
    ownerName: { type: String, default: '', trim: true },
    email: { type: String, default: '', trim: true, lowercase: true, index: true },
    city: { type: String, default: '', trim: true },
    state: { type: String, default: '', trim: true },
    district: { type: String, default: '', trim: true },
    country: { type: String, default: 'India', trim: true },
    address: { type: String, default: '', trim: true },
    about: { type: String, default: '', trim: true },
    instagram: { type: String, default: '', trim: true },
    youtube: { type: String, default: '', trim: true },
    website: { type: String, default: '', trim: true },
    specialties: { type: String, default: '', trim: true },
    categories: { type: [String], default: [] },
    latitude: { type: Number, default: null },
    longitude: { type: Number, default: null },
    logoUrl: { type: String, default: '' },
    paymentQrUrl: { type: String, default: '' },
    isReviewAccount: { type: Boolean, default: false },
    // Set when the studio location was picked from Google Maps in the app.
    // Users without it are "legacy" (location typed or guessed from text)
    // and are asked to re-pick their location on every app open.
    locationVerifiedAt: { type: Date, default: null },
    locationPlaceId: { type: String, default: '', trim: true },
    // Denormalised from the Review collection (see reviewService) so Discover
    // listings can show ratings without an extra query per photographer.
    ratingAverage: { type: Number, default: 0, min: 0, max: 5 },
    ratingCount: { type: Number, default: 0, min: 0 },
  },
  {
    timestamps: true,
  },
);

// Partial indexes: Google-only users have no phone and phone users have no
// googleId, so empty/null values must not count towards uniqueness.
userSchema.index(
  { phone: 1 },
  { unique: true, partialFilterExpression: { phone: { $type: 'string', $gt: '' } } },
);
userSchema.index(
  { googleId: 1 },
  { unique: true, partialFilterExpression: { googleId: { $type: 'string', $gt: '' } } },
);
userSchema.index(
  { appleId: 1 },
  { unique: true, partialFilterExpression: { appleId: { $type: 'string', $gt: '' } } },
);

// "Near me" bounding-box queries (see userRepository.findPhotographersNear).
userSchema.index({ latitude: 1, longitude: 1 });

userSchema.statics.migrateIndexes = async function migrateIndexes() {
  let existing = [];
  try {
    existing = await this.collection.indexes();
  } catch (error) {
    if (error.codeName !== 'NamespaceNotFound') throw error;
  }
  for (const name of ['phone_1', 'googleId_1', 'appleId_1']) {
    const index = existing.find((item) => item.name === name);
    if (index && !index.partialFilterExpression) {
      await this.collection.dropIndex(name);
    }
  }
  await this.createIndexes();
};

userSchema.plugin(dataSecurity.encryptedFieldsPlugin, {
  deterministicFields: [],
  fields: [],
});

userSchema.methods.toPublicJSON = function toPublicJSON() {
  // Phone and email are stored as plain text. dataSecurity.decrypt is
  // backwards-compatible: plain values pass through unchanged.
  const plainPhone = dataSecurity.decrypt(this.phone || '');
  const plainEmail = dataSecurity.decrypt(this.email || '');
  return {
    id: this._id.toString(),
    username: this.username,
    phone: plainPhone,
    maskedPhone: dataSecurity.maskPhone(plainPhone),
    studioName: this.studioName || '',
    ownerName: this.ownerName || this.username,
    email: plainEmail,
    maskedEmail: dataSecurity.maskEmail(plainEmail),
    city: this.city || '',
    state: this.state || '',
    district: this.district || '',
    country: this.country || 'India',
    address: dataSecurity.decrypt(this.address || ''),
    about: this.about || '',
    instagram: this.instagram || '',
    youtube: this.youtube || '',
    website: this.website || '',
    specialties: this.specialties || '',
    categories: Array.isArray(this.categories) ? this.categories : [],
    latitude: typeof this.latitude === 'number' ? this.latitude : null,
    longitude: typeof this.longitude === 'number' ? this.longitude : null,
    logoUrl: this.logoUrl || '',
    paymentQrUrl: this.paymentQrUrl || '',
    googleId: this.googleId || '',
    appleId: this.appleId || '',
    locationVerified: Boolean(this.locationVerifiedAt),
    ratingAverage: typeof this.ratingAverage === 'number' ? this.ratingAverage : 0,
    ratingCount: typeof this.ratingCount === 'number' ? this.ratingCount : 0,
  };
};

module.exports = mongoose.model('User', userSchema);
