const mongoose = require('mongoose');

/**
 * A photographer's rating (1–5 stars) and optional written review of another
 * photographer. One review per reviewer per photographer: rating again
 * updates the existing review instead of adding a second one.
 */
const reviewSchema = new mongoose.Schema(
  {
    reviewerId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true, index: true },
    revieweeId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true },
    rating: {
      type: Number,
      required: true,
      min: 1,
      max: 5,
      validate: { validator: Number.isInteger, message: 'Rating must be a whole number of stars.' },
    },
    comment: { type: String, default: '', trim: true, maxlength: 1000 },
  },
  { timestamps: true },
);

reviewSchema.index({ reviewerId: 1, revieweeId: 1 }, { unique: true });
// Newest-first listing of a photographer's reviews.
reviewSchema.index({ revieweeId: 1, updatedAt: -1 });

module.exports = mongoose.model('Review', reviewSchema);
