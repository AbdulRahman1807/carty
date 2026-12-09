# frozen_string_literal: true

namespace :ai do
  namespace :catalog_words do
    desc "Build the spell corrector's word list for every store, or one: ORG_ID=1 (run after deploying; the hourly job keeps it current)"
    task refresh: :environment do
      org_ids = ENV["ORG_ID"].present? ? [ENV["ORG_ID"].to_i] : Product.where(status: "active").distinct.pluck(:org_id)
      org_ids.each do |org_id|
        puts "org #{org_id}: #{Ai::CatalogVocabulary.refresh(org_id)} words"
      end
    end
  end
end
