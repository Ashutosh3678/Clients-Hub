const jwt = require('jsonwebtoken');
const UserDevice = require('../models/UserDevice');
const logger = require('../config/logger');

/**
 * Socket.IO authentication middleware.
 * Verifies the JWT token and ensures the device is actively registered
 * and not revoked.
 */
async function socketAuthMiddleware(socket, next) {
  try {
    const handshakeAuth = socket.handshake.auth || {};
    const handshakeHeaders = socket.handshake.headers || {};

    // 1. Extract JWT
    let token = handshakeAuth.token || '';
    if (!token && handshakeHeaders.authorization) {
      const parts = handshakeHeaders.authorization.split(' ');
      if (parts.length === 2 && parts[0] === 'Bearer') {
        token = parts[1];
      }
    }

    if (!token) {
      return next(new Error('Authentication token required'));
    }

    // 2. Verify JWT signature and expiration
    let decoded;
    try {
      decoded = jwt.verify(token, process.env.JWT_SECRET, {
        algorithms: ['HS256'],
      });
    } catch (_) {
      return next(new Error('Invalid or expired authentication token'));
    }

    if (!decoded.id || typeof decoded.id !== 'string') {
      return next(new Error('Invalid token subject'));
    }

    const userId = decoded.id;

    // 3. Extract and validate deviceId
    const rawDeviceId =
      handshakeAuth.deviceId ||
      handshakeHeaders['x-device-id'] ||
      socket.handshake.query?.deviceId;

    const deviceId =
      typeof rawDeviceId === 'string' ? rawDeviceId.trim() : '';

    if (!deviceId || deviceId.length < 8 || deviceId.length > 128) {
      return next(new Error('Valid deviceId required'));
    }

    // 4. Validate device in MongoDB (persisted state check)
    const device = await UserDevice.findOne({
      deviceId,
      userId,
    });

    if (!device) {
      return next(new Error('Device not registered'));
    }

    if (!device.isActive) {
      return next(new Error('Device session has been revoked'));
    }

    // 5. Attach validated context to socket
    socket.userId = userId;
    socket.deviceId = deviceId;
    socket.userDevice = device;

    // Update lastSeenAt asynchronously
    UserDevice.updateOne(
      { _id: device._id },
      { $set: { lastSeenAt: new Date() } }
    ).catch(() => {});

    return next();
  } catch (error) {
    logger.error('Socket authentication unexpected error', error);
    return next(new Error('Authentication failed'));
  }
}

module.exports = { socketAuthMiddleware };
