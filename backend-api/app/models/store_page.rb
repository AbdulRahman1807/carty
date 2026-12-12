# frozen_string_literal: true

# A page the store writes itself: "about" (plain text in body) or "faq" (questions and answers in
# entries). Plain text only, with limits so a page can't grow without bound. A page with nothing
# in it counts as not there: it isn't linked, listed in the sitemap or served.
class StorePage < ApplicationRecord
  SLUGS = %w[about faq].freeze
  ABOUT_MAX_LENGTH = 10_000
  MAX_FAQ_ENTRIES = 30
  QUESTION_MAX_LENGTH = 200
  ANSWER_MAX_LENGTH = 2000

  belongs_to :organization, foreign_key: :org_id, inverse_of: :store_pages

  before_validation :clean_text

  validates :slug, inclusion: { in: SLUGS }, uniqueness: { scope: :org_id }
  validates :body, length: { maximum: ABOUT_MAX_LENGTH }, allow_nil: true
  validate :entries_are_valid

  # Which of the store's pages have something to show: { "about" => true, "faq" => false }.
  def self.published_for(org_id)
    pages = where(org_id: org_id).index_by(&:slug)
    SLUGS.index_with { |slug| pages[slug]&.content? || false }
  end

  def content?
    slug == "about" ? body.present? : entries.present?
  end

  private

  def clean_text
    self.body = HtmlSanitizerService.plain_text(body).strip.presence if body
    self.entries = Array(entries).filter_map do |entry|
      next unless entry.respond_to?(:to_h)

      pair = entry.to_h.stringify_keys.slice("question", "answer")
      question = HtmlSanitizerService.plain_text(pair["question"].to_s).squish
      answer = HtmlSanitizerService.plain_text(pair["answer"].to_s).strip
      { "question" => question, "answer" => answer } unless question.empty? && answer.empty?
    end
  end

  def entries_are_valid
    return errors.add(:entries, "can't be added to this page") if slug != "faq" && entries.present?
    return if entries.blank?

    errors.add(:entries, "can have at most #{MAX_FAQ_ENTRIES} questions") if entries.size > MAX_FAQ_ENTRIES
    entries.each_with_index do |entry, index|
      position = index + 1
      errors.add(:entries, "question #{position} needs both a question and an answer") if entry["question"].blank? || entry["answer"].blank?
      errors.add(:entries, "question #{position} is longer than #{QUESTION_MAX_LENGTH} characters") if entry["question"].length > QUESTION_MAX_LENGTH
      errors.add(:entries, "answer #{position} is longer than #{ANSWER_MAX_LENGTH} characters") if entry["answer"].length > ANSWER_MAX_LENGTH
    end
  end
end
