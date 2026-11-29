const mongoose = require('mongoose');

/**
 * A user-consented report of a chat message. The server never sees message
 * plaintext unless the reporter explicitly chose to include it (messageBody).
 */
const messageReportSchema = new mongoose.Schema(
  {
    reportId: { type: String, required: true, trim: true, maxlength: 128 },
    reporterUserId: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      required: true,
      index: true,
    },
    conversationId: { type: String, required: true, trim: true, maxlength: 128 },
    messageId: { type: String, default: '', trim: true, maxlength: 128 },
    senderUserId: { type: String, required: true, trim: true, maxlength: 128, index: true },
    senderDeviceId: { type: String, default: '', trim: true, maxlength: 128 },
    reason: { type: String, required: true, trim: true, maxlength: 64 },
    messageTimestamp: { type: Date, default: null },
    messageBody: { type: String, default: null, maxlength: 8000 },
    additionalComments: { type: String, default: null, maxlength: 2000 },
    hasAttachment: { type: Boolean, default: false },
    status: {
      type: String,
      enum: ['open', 'reviewing', 'actioned', 'dismissed'],
      default: 'open',
      index: true,
    },
  },
  { timestamps: true },
);

// A reporter can submit a given report only once (client retries are idempotent).
messageReportSchema.index({ reporterUserId: 1, reportId: 1 }, { unique: true });

module.exports = mongoose.model('MessageReport', messageReportSchema);
