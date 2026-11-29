const mongoose = require('mongoose');

const userDeviceSchema = new mongoose.Schema(
  {
    userId: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      required: true,
      index: true,
    },
    deviceId: {
      type: String,
      required: true,
      unique: true,
      trim: true,
      minlength: 8,
      maxlength: 128,
    },
    deviceName: {
      type: String,
      default: 'Mobile Device',
      trim: true,
      maxlength: 64,
    },
    platform: {
      type: String,
      enum: ['ios', 'android', 'web', 'desktop'],
      required: true,
    },
    apnsPushToken: {
      type: String,
      default: null,
      trim: true,
    },
    fcmPushToken: {
      type: String,
      default: null,
      trim: true,
    },
    isActive: {
      type: Boolean,
      default: true,
      index: true,
    },
    lastSeenAt: {
      type: Date,
      default: Date.now,
    },
    revokedAt: {
      type: Date,
      default: null,
    },
  },
  {
    timestamps: true,
  },
);

userDeviceSchema.index({ userId: 1, isActive: 1 });

userDeviceSchema.methods.toPublicJSON = function toPublicJSON() {
  return {
    id: this._id.toString(),
    userId: this.userId.toString(),
    deviceId: this.deviceId,
    deviceName: this.deviceName,
    platform: this.platform,
    isActive: this.isActive,
    lastSeenAt: this.lastSeenAt,
    revokedAt: this.revokedAt,
    createdAt: this.createdAt,
  };
};

module.exports = mongoose.model('UserDevice', userDeviceSchema);
