const UserDevice = require('../models/UserDevice');
const DeviceKeyBundle = require('../models/DeviceKeyBundle');
const socketService = require('../services/socketService');
const logger = require('../config/logger');

const ALLOWED_PLATFORMS = ['ios', 'android', 'web', 'desktop'];
const DEVICE_ID_REGEX = /^[a-zA-Z0-9_-]{8,128}$/;

/**
 * Register or update a device for the authenticated user.
 * Enforces strictly ONE active messaging device per account.
 */
async function registerDevice(req, res) {
  const { deviceId, platform, deviceName, apnsPushToken, fcmPushToken } = req.body;

  if (!deviceId || typeof deviceId !== 'string' || !DEVICE_ID_REGEX.test(deviceId.trim())) {
    return res.status(400).json({
      success: false,
      message: 'deviceId must be an alphanumeric string between 8 and 128 characters.',
      code: 'INVALID_DEVICE_ID',
    });
  }

  if (!platform || typeof platform !== 'string' || !ALLOWED_PLATFORMS.includes(platform.trim().toLowerCase())) {
    return res.status(400).json({
      success: false,
      message: `platform must be one of: ${ALLOWED_PLATFORMS.join(', ')}`,
      code: 'INVALID_PLATFORM',
    });
  }

  const cleanDeviceId = deviceId.trim();
  const cleanPlatform = platform.trim().toLowerCase();
  const cleanDeviceName =
    typeof deviceName === 'string' && deviceName.trim().length > 0
      ? deviceName.trim().slice(0, 64)
      : 'Mobile Device';

  try {
    // 0. A deviceId is bound to the account that first registered it. Without
    // this check another user could re-register a known deviceId and take
    // over its socket room and pending ciphertext.
    const existingOwner = await UserDevice.findOne({ deviceId: cleanDeviceId }).select('userId');
    if (existingOwner && existingOwner.userId.toString() !== String(req.userId)) {
      return res.status(409).json({
        success: false,
        message: 'This device identifier is already registered to another account.',
        code: 'DEVICE_ID_CONFLICT',
      });
    }

    // 1. Single-active-device enforcement: find other active devices for this user
    const otherActiveDevices = await UserDevice.find({
      userId: req.userId,
      deviceId: { $ne: cleanDeviceId },
      isActive: true,
    });

    if (otherActiveDevices.length > 0) {
      const otherDeviceIds = otherActiveDevices.map((d) => d.deviceId);

      // Atomically deactivate older devices
      await UserDevice.updateMany(
        { _id: { $in: otherActiveDevices.map((d) => d._id) } },
        { $set: { isActive: false, revokedAt: new Date() } }
      );

      // Disconnect active socket connections for the evicted devices
      for (const oldId of otherDeviceIds) {
        socketService.evictDevice(oldId, 'Signed in on another device');
      }

      logger.info('Deactivated older active devices for user', {
        userId: req.userId,
        deactivatedCount: otherDeviceIds.length,
        newDeviceId: cleanDeviceId,
      });
    }

    // 2. Upsert the current device as active
    const device = await UserDevice.findOneAndUpdate(
      { deviceId: cleanDeviceId },
      {
        userId: req.userId,
        platform: cleanPlatform,
        deviceName: cleanDeviceName,
        apnsPushToken: typeof apnsPushToken === 'string' ? apnsPushToken.trim() : null,
        fcmPushToken: typeof fcmPushToken === 'string' ? fcmPushToken.trim() : null,
        isActive: true,
        revokedAt: null,
        lastSeenAt: new Date(),
      },
      { upsert: true, new: true, setDefaultsOnInsert: true }
    );

    return res.status(200).json({
      success: true,
      message: 'Device registered successfully',
      device: device.toPublicJSON(),
    });
  } catch (error) {
    logger.error('Failed to register device', { userId: req.userId, error: error.message });
    return res.status(500).json({
      success: false,
      message: 'Unable to register device.',
      code: 'INTERNAL_ERROR',
    });
  }
}

/**
 * List all registered devices for the authenticated user.
 */
async function listDevices(req, res) {
  try {
    const devices = await UserDevice.find({ userId: req.userId }).sort({ updatedAt: -1 });
    return res.status(200).json({
      success: true,
      devices: devices.map((d) => d.toPublicJSON()),
    });
  } catch (error) {
    return res.status(500).json({
      success: false,
      message: 'Unable to list devices.',
      code: 'INTERNAL_ERROR',
    });
  }
}

/**
 * Revoke a specific device belonging to the authenticated user.
 * Deactivates device, cleans up key bundles, and terminates active sockets.
 */
async function revokeDevice(req, res) {
  const { deviceId } = req.params;

  if (!deviceId || typeof deviceId !== 'string') {
    return res.status(400).json({
      success: false,
      message: 'deviceId parameter is required.',
      code: 'DEVICE_ID_REQUIRED',
    });
  }

  const cleanDeviceId = deviceId.trim();

  try {
    const device = await UserDevice.findOne({
      deviceId: cleanDeviceId,
      userId: req.userId,
    });

    if (!device) {
      return res.status(404).json({
        success: false,
        message: 'Device not found.',
        code: 'DEVICE_NOT_FOUND',
      });
    }

    if (!device.isActive) {
      return res.status(200).json({
        success: true,
        message: 'Device is already revoked.',
        device: device.toPublicJSON(),
      });
    }

    // 1. Mark device as revoked in MongoDB (persisted state)
    device.isActive = false;
    device.revokedAt = new Date();
    await device.save();

    // 2. Remove key bundle for this device
    await DeviceKeyBundle.deleteOne({
      deviceId: cleanDeviceId,
      userId: req.userId,
    });

    // 3. Terminate any active socket connections for this device
    socketService.evictDevice(cleanDeviceId, 'Device revoked by user');

    logger.info('Device revoked successfully', {
      userId: req.userId,
      deviceId: cleanDeviceId,
    });

    return res.status(200).json({
      success: true,
      message: 'Device revoked successfully.',
      device: device.toPublicJSON(),
    });
  } catch (error) {
    logger.error('Failed to revoke device', { userId: req.userId, error: error.message });
    return res.status(500).json({
      success: false,
      message: 'Unable to revoke device.',
      code: 'INTERNAL_ERROR',
    });
  }
}

module.exports = {
  registerDevice,
  listDevices,
  revokeDevice,
};
