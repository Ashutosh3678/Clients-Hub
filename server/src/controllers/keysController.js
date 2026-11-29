const mongoose = require('mongoose');
const DeviceKeyBundle = require('../models/DeviceKeyBundle');
const UserDevice = require('../models/UserDevice');
const logger = require('../config/logger');

const BASE64_REGEX = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;

/**
 * Publish or update public key bundle for the active authenticated device.
 * Staged/Controlled test-state ready.
 */
async function publishKeyBundle(req, res) {
  const { identityKeys, bundleSignature, fallbackKey, oneTimeKeys } = req.body;

  // 1. Validate identity keys
  if (
    !identityKeys ||
    typeof identityKeys !== 'object' ||
    typeof identityKeys.ed25519 !== 'string' ||
    typeof identityKeys.curve25519 !== 'string' ||
    !identityKeys.ed25519.trim() ||
    !identityKeys.curve25519.trim()
  ) {
    return res.status(400).json({
      success: false,
      message: 'identityKeys must include valid ed25519 and curve25519 public keys.',
      code: 'INVALID_IDENTITY_KEYS',
    });
  }

  // 2. Validate bundle signature
  if (!bundleSignature || typeof bundleSignature !== 'string' || !bundleSignature.trim()) {
    return res.status(400).json({
      success: false,
      message: 'bundleSignature is required to verify identity key authenticity.',
      code: 'INVALID_BUNDLE_SIGNATURE',
    });
  }

  // 3. Validate one-time keys array
  const sanitizedOneTimeKeys = [];
  if (Array.isArray(oneTimeKeys)) {
    if (oneTimeKeys.length > 100) {
      return res.status(400).json({
        success: false,
        message: 'Cannot upload more than 100 one-time keys in a single batch.',
        code: 'OTK_BATCH_TOO_LARGE',
      });
    }

    for (const otk of oneTimeKeys) {
      if (
        !otk ||
        typeof otk !== 'object' ||
        typeof otk.keyId !== 'string' ||
        typeof otk.publicKey !== 'string' ||
        typeof otk.signature !== 'string' ||
        !otk.keyId.trim() ||
        !otk.publicKey.trim() ||
        !otk.signature.trim()
      ) {
        return res.status(400).json({
          success: false,
          message: 'Each oneTimeKey must contain a valid keyId, publicKey, and signature.',
          code: 'MALFORMED_OTK',
        });
      }
      sanitizedOneTimeKeys.push({
        keyId: otk.keyId.trim(),
        publicKey: otk.publicKey.trim(),
        signature: otk.signature.trim(),
        isConsumed: false,
      });
    }
  }

  // 4. Validate fallback key if provided
  let sanitizedFallback = null;
  if (fallbackKey && typeof fallbackKey === 'object') {
    if (
      typeof fallbackKey.keyId === 'string' &&
      typeof fallbackKey.publicKey === 'string' &&
      typeof fallbackKey.signature === 'string' &&
      fallbackKey.keyId.trim() &&
      fallbackKey.publicKey.trim() &&
      fallbackKey.signature.trim()
    ) {
      sanitizedFallback = {
        keyId: fallbackKey.keyId.trim(),
        publicKey: fallbackKey.publicKey.trim(),
        signature: fallbackKey.signature.trim(),
      };
    } else {
      return res.status(400).json({
        success: false,
        message: 'fallbackKey must contain keyId, publicKey, and signature.',
        code: 'MALFORMED_FALLBACK_KEY',
      });
    }
  }

  try {
    const bundle = await DeviceKeyBundle.findOneAndUpdate(
      {
        deviceId: req.deviceId,
      },
      {
        userId: req.userId,
        identityKeys: {
          ed25519: identityKeys.ed25519.trim(),
          curve25519: identityKeys.curve25519.trim(),
        },
        bundleSignature: bundleSignature.trim(),
        fallbackKey: sanitizedFallback,
        oneTimeKeys: sanitizedOneTimeKeys,
      },
      {
        upsert: true,
        new: true,
        setDefaultsOnInsert: true,
      }
    );

    return res.status(200).json({
      success: true,
      message: 'Key bundle published successfully',
      publishedCount: sanitizedOneTimeKeys.length,
      hasFallbackKey: Boolean(sanitizedFallback),
      updatedAt: bundle.updatedAt,
    });
  } catch (error) {
    logger.error('Failed to publish key bundle', { userId: req.userId, error: error.message });
    return res.status(500).json({
      success: false,
      message: 'Unable to publish key bundle.',
      code: 'INTERNAL_ERROR',
    });
  }
}

/**
 * Atomically claim an active key bundle and one-time key for a recipient user.
 */
async function claimKeyBundle(req, res) {
  const { userId: targetUserId } = req.params;

  if (!mongoose.Types.ObjectId.isValid(targetUserId)) {
    return res.status(400).json({
      success: false,
      message: 'Invalid recipient userId format.',
      code: 'INVALID_USER_ID',
    });
  }

  try {
    // 1. Locate active device for target user
    const targetDevice = await UserDevice.findOne({
      userId: targetUserId,
      isActive: true,
    });

    if (!targetDevice) {
      return res.status(404).json({
        success: false,
        message: 'Recipient has no active messaging device.',
        code: 'NO_ACTIVE_DEVICE',
      });
    }

    // 2. Perform atomic claim operation
    const claimedData = await DeviceKeyBundle.claimKeyForDevice({
      targetDeviceId: targetDevice.deviceId,
      targetUserId,
      claimedByUserId: req.userId,
    });

    if (!claimedData) {
      return res.status(404).json({
        success: false,
        message: 'Recipient device has no published key bundle.',
        code: 'BUNDLE_NOT_FOUND',
      });
    }

    if (claimedData.exhausted) {
      return res.status(409).json({
        success: false,
        message: 'All one-time prekeys have been consumed and no fallback key is available.',
        code: 'PREKEYS_EXHAUSTED',
      });
    }

    return res.status(200).json({
      success: true,
      data: claimedData,
    });
  } catch (error) {
    logger.error('Failed to claim key bundle', {
      caller: req.userId,
      target: targetUserId,
      error: error.message,
    });
    return res.status(500).json({
      success: false,
      message: 'Unable to claim recipient keys.',
      code: 'INTERNAL_ERROR',
    });
  }
}

/**
 * Check remaining unconsumed one-time keys for current device.
 */
async function getKeyCounts(req, res) {
  try {
    const bundle = await DeviceKeyBundle.findOne({
      deviceId: req.deviceId,
      userId: req.userId,
    }).select('oneTimeKeys fallbackKey');

    if (!bundle) {
      return res.status(200).json({
        success: true,
        remainingOneTimeKeys: 0,
        hasFallbackKey: false,
      });
    }

    const remaining = bundle.oneTimeKeys.filter((k) => !k.isConsumed).length;
    return res.status(200).json({
      success: true,
      remainingOneTimeKeys: remaining,
      hasFallbackKey: Boolean(bundle.fallbackKey?.publicKey),
    });
  } catch (error) {
    return res.status(500).json({
      success: false,
      message: 'Unable to fetch key counts.',
      code: 'INTERNAL_ERROR',
    });
  }
}

/**
 * Non-destructive lookup of public identity keys and bundle signature for a specific device.
 * Used for verifying sender identity or safety numbers without consuming one-time prekeys.
 */
async function getDeviceIdentityKeys(req, res) {
  const { deviceId } = req.params;

  if (!deviceId || typeof deviceId !== 'string') {
    return res.status(400).json({
      success: false,
      message: 'Valid deviceId parameter is required.',
      code: 'DEVICE_ID_REQUIRED',
    });
  }

  const cleanDeviceId = deviceId.trim();

  try {
    const bundle = await DeviceKeyBundle.findOne({
      deviceId: cleanDeviceId,
    }).select('deviceId userId identityKeys bundleSignature');

    if (!bundle) {
      return res.status(404).json({
        success: false,
        message: 'Device key bundle not found.',
        code: 'BUNDLE_NOT_FOUND',
      });
    }

    return res.status(200).json({
      success: true,
      data: {
        deviceId: bundle.deviceId,
        userId: bundle.userId.toString(),
        identityKeys: bundle.identityKeys,
        bundleSignature: bundle.bundleSignature,
      },
    });
  } catch (error) {
    logger.error('Failed to get device identity keys', {
      deviceId: cleanDeviceId,
      error: error.message,
    });
    return res.status(500).json({
      success: false,
      message: 'Unable to fetch device keys.',
      code: 'INTERNAL_ERROR',
    });
  }
}

module.exports = {
  publishKeyBundle,
  claimKeyBundle,
  getKeyCounts,
  getDeviceIdentityKeys,
};
