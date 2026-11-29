const mongoose = require('mongoose');

const conversationSchema = new mongoose.Schema(
  {
    type: {
      type: String,
      enum: ['direct', 'group'],
      default: 'direct',
      required: true,
    },
    participants: [
      {
        type: mongoose.Schema.Types.ObjectId,
        ref: 'User',
        required: true,
      },
    ],
    groupName: {
      type: String,
      default: null,
      trim: true,
      maxlength: 100,
    },
    groupAdminId: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      default: null,
    },
    groupVersion: {
      type: Number,
      default: 1,
    },
    lastMessageAt: {
      type: Date,
      default: Date.now,
      index: true,
    },
    lastMessageSenderId: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      default: null,
    },
    isArchived: {
      type: Boolean,
      default: false,
    },
  },
  {
    timestamps: true,
  },
);

conversationSchema.index({ participants: 1 });
conversationSchema.index({ lastMessageAt: -1 });

/**
 * Finds an existing 1-to-1 conversation between two users or creates a new one.
 */
conversationSchema.statics.findOrCreateDirectConversation = async function (
  userAId,
  userBId,
) {
  const userAStr = userAId.toString();
  const userBStr = userBId.toString();

  if (userAStr === userBStr) {
    throw new Error('Cannot create a direct conversation with yourself');
  }

  const existing = await this.findOne({
    type: 'direct',
    participants: { $all: [userAId, userBId], $size: 2 },
  });

  if (existing) {
    return existing;
  }

  return this.create({
    type: 'direct',
    participants: [userAId, userBId],
    lastMessageAt: new Date(),
  });
};

module.exports = mongoose.model('Conversation', conversationSchema);
