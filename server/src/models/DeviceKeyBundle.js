const mongoose = require('mongoose');

const oneTimeKeySchema = new mongoose.Schema(
  {
    keyId: {
      type: String,
      required: true,
      trim: true,
    },
    publicKey: {
      type: String,
      required: true,
      trim: true,
    },
    signature: {
      type: String,
      required: true,
      trim: true,
    },
    isConsumed: {
      type: Boolean,
      default: false,
      index: true,
    },
    consumedAt: {
      type: Date,
      default: null,
    },
    consumedBy: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      default: null,
    },
  },
  { _id: false },
);

const deviceKeyBundleSchema = new mongoose.Schema(
  {
    deviceId: {
      type: String,
      required: true,
      unique: true,
      trim: true,
      index: true,
    },
    userId: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      required: true,
      index: true,
    },
    identityKeys: {
      ed25519: {
        type: String,
        required: true,
        trim: true,
      },
      curve25519: {
        type: String,
        required: true,
        trim: true,
      },
    },
    bundleSignature: {
      type: String,
      required: true,
      trim: true,
    },
    fallbackKey: {
      keyId: { type: String, trim: true, default: null },
      publicKey: { type: String, trim: true, default: null },
      signature: { type: String, trim: true, default: null },
    },
    oneTimeKeys: {
      type: [oneTimeKeySchema],
      default: [],
    },
  },
  {
    timestamps: true,
  },
);

/**
 * Atomically claim an unconsumed one-time prekey for a target device.
 * If all one-time keys are consumed, returns the fallback key (if present).
 * Prevents race conditions and double-spending of OTKs.
 */
deviceKeyBundleSchema.statics.claimKeyForDevice = async function claimKeyForDevice({
  targetDeviceId,
  targetUserId,
  claimedByUserId,
}) {
  // First, attempt atomic claim of an unconsumed OTK
  const updatedBundle = await this.findOneAndUpdate(
    {
      deviceId: targetDeviceId,
      userId: targetUserId,
      'oneTimeKeys.isConsumed': false,
    },
    {
      $set: {
        'oneTimeKeys.$.isConsumed': true,
        'oneTimeKeys.$.consumedAt': new Date(),
        'oneTimeKeys.$.consumedBy': claimedByUserId,
      },
    },
    {
      new: false, // returns document before update to isolate which element matched
      select: 'deviceId userId identityKeys fallbackKey oneTimeKeys bundleSignature',
    },
  );

  if (updatedBundle) {
    // Find the key that was targeted
    const claimedKey = updatedBundle.oneTimeKeys.find((k) => !k.isConsumed);
    return {
      deviceId: updatedBundle.deviceId,
      userId: updatedBundle.userId.toString(),
      identityKeys: updatedBundle.identityKeys,
      bundleSignature: updatedBundle.bundleSignature,
      claimedOneTimeKey: claimedKey
        ? {
            keyId: claimedKey.keyId,
            publicKey: claimedKey.publicKey,
            signature: claimedKey.signature,
          }
        : null,
      isFallback: false,
    };
  }

  // If no unconsumed OTK was found, fall back to fallbackKey only if valid and available
  const fallbackBundle = await this.findOne({
    deviceId: targetDeviceId,
    userId: targetUserId,
  }).select('deviceId userId identityKeys fallbackKey bundleSignature');

  if (!fallbackBundle) {
    return null;
  }

  const hasFallback = Boolean(
    fallbackBundle.fallbackKey &&
      typeof fallbackBundle.fallbackKey.publicKey === 'string' &&
      fallbackBundle.fallbackKey.publicKey.trim() &&
      typeof fallbackBundle.fallbackKey.signature === 'string' &&
      fallbackBundle.fallbackKey.signature.trim()
  );

  if (!hasFallback) {
    // Both one-time prekeys and fallback key are exhausted
    return {
      deviceId: fallbackBundle.deviceId,
      userId: fallbackBundle.userId.toString(),
      exhausted: true,
    };
  }

  return {
    deviceId: fallbackBundle.deviceId,
    userId: fallbackBundle.userId.toString(),
    identityKeys: fallbackBundle.identityKeys,
    bundleSignature: fallbackBundle.bundleSignature,
    claimedOneTimeKey: {
      keyId: fallbackBundle.fallbackKey.keyId,
      publicKey: fallbackBundle.fallbackKey.publicKey.trim(),
      signature: fallbackBundle.fallbackKey.signature.trim(),
    },
    isFallback: true,
  };
};

module.exports = mongoose.model('DeviceKeyBundle', deviceKeyBundleSchema);
