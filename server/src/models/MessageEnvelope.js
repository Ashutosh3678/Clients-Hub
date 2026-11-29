const mongoose = require('mongoose');

const messageEnvelopeSchema = new mongoose.Schema(
  {
    version: {
      type: Number,
      default: 1,
      required: true,
    },
    clientMessageId: {
      type: String,
      required: true,
      trim: true,
      minlength: 8,
      maxlength: 128,
      index: true,
    },
    conversationId: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'Conversation',
      required: true,
      index: true,
    },
    senderUserId: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      required: true,
      index: true,
    },
    senderDeviceId: {
      type: String,
      required: true,
      trim: true,
    },
    senderIdentityKey: {
      type: String,
      required: true,
      trim: true,
    },
    senderSigningKey: {
      type: String,
      default: null,
      trim: true,
    },
    recipientUserId: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      default: null,
      index: true,
    },
    recipientDeviceId: {
      type: String,
      default: null,
      trim: true,
      index: true,
    },
    olmPayload: {
      messageType: {
        type: Number,
        enum: [0, 1], // 0 = PreKeyMessage, 1 = Normal OlmMessage
        required: true,
      },
      ciphertext: {
        type: String,
        required: true,
        trim: true,
      },
    },
    serverReceivedAt: {
      type: Date,
      default: Date.now,
      index: true,
    },
    deliveredAt: {
      type: Date,
      default: null,
    },
    readAt: {
      type: Date,
      default: null,
    },
  },
  {
    timestamps: true,
  },
);

// Compound unique index for client message deduplication / idempotency
messageEnvelopeSchema.index(
  { conversationId: 1, senderUserId: 1, clientMessageId: 1 },
  { unique: true },
);

// Compound index for cursor-based message history retrieval
messageEnvelopeSchema.index({ conversationId: 1, createdAt: -1 });

// Auto-purge message envelopes after 90 days to manage storage cleanly
messageEnvelopeSchema.index({ createdAt: 1 }, { expireAfterSeconds: 7776000 });

messageEnvelopeSchema.methods.toClientJSON = function () {
  return {
    id: this._id.toString(),
    clientMessageId: this.clientMessageId,
    conversationId: this.conversationId.toString(),
    senderUserId: this.senderUserId.toString(),
    senderDeviceId: this.senderDeviceId,
    senderIdentityKey: this.senderIdentityKey,
    senderSigningKey: this.senderSigningKey,
    recipientUserId: this.recipientUserId ? this.recipientUserId.toString() : null,
    recipientDeviceId: this.recipientDeviceId,
    olmPayload: this.olmPayload,
    serverReceivedAt: this.serverReceivedAt.toISOString(),
    deliveredAt: this.deliveredAt ? this.deliveredAt.toISOString() : null,
    readAt: this.readAt ? this.readAt.toISOString() : null,
  };
};

module.exports = mongoose.model('MessageEnvelope', messageEnvelopeSchema);
