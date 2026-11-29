const UserDevice = require('../models/UserDevice');

/**
 * Middleware that ensures the request contains an active, validated deviceId
 * bound to the authenticated user.
 * Rejects revoked or inactive devices with 403 Forbidden.
 */
async function requireActiveDevice(req, res, next) {
  if (!req.userId) {
    return res.status(401).json({
      success: false,
      message: 'Please sign in to continue.',
      code: 'AUTH_REQUIRED',
    });
  }

  const rawDeviceId =
    req.headers['x-device-id'] ||
    req.body?.deviceId ||
    req.query?.deviceId;

  const deviceId = typeof rawDeviceId === 'string' ? rawDeviceId.trim() : '';

  if (!deviceId || deviceId.length < 8 || deviceId.length > 128) {
    return res.status(400).json({
      success: false,
      message: 'Valid x-device-id header or parameter is required.',
      code: 'DEVICE_ID_REQUIRED',
    });
  }

  try {
    const device = await UserDevice.findOne({
      deviceId,
      userId: req.userId,
    });

    if (!device) {
      return res.status(403).json({
        success: false,
        message: 'Device not registered for this user.',
        code: 'DEVICE_NOT_FOUND',
      });
    }

    if (!device.isActive) {
      return res.status(403).json({
        success: false,
        message: 'This device has been revoked or signed out.',
        code: 'DEVICE_REVOKED',
      });
    }

    // Attach validated device context
    req.deviceId = device.deviceId;
    req.userDevice = device;

    // Update lastSeenAt asynchronously
    UserDevice.updateOne(
      { _id: device._id },
      { $set: { lastSeenAt: new Date() } }
    ).catch(() => {});

    return next();
  } catch (error) {
    return res.status(500).json({
      success: false,
      message: 'Unable to verify device session.',
      code: 'INTERNAL_ERROR',
    });
  }
}

module.exports = { requireActiveDevice };
