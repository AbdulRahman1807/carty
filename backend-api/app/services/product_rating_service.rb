# app/services/product_rating_service.rb
# frozen_string_literal: true

class ProductRatingService
  def self.aggregates_for(product)
    return empty_aggregates unless product.present?

    approved_reviews = product.reviews.approved
    count = approved_reviews.count

    return empty_aggregates if count.zero?

    avg = approved_reviews.average(:rating).to_d.round(2, BigDecimal::ROUND_HALF_UP).to_f
    distribution = approved_reviews.group(:rating).count
    distribution_map = (1..5).each_with_object({}) do |r, h|
      h[r] = distribution[r] || 0
    end

    {
      reviews_count: count,
      average_rating: avg,
      rating_distribution: distribution_map
    }
  end

  def self.empty_aggregates
    {
      reviews_count: 0,
      average_rating: 0.0,
      rating_distribution: { 1 => 0, 2 => 0, 3 => 0, 4 => 0, 5 => 0 }
    }
  end
end
