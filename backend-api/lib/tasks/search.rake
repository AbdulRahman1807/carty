# frozen_string_literal: true

namespace :search do
  desc "Rebuild the Typesense product search index from the database"
  task reindex: :environment do
    abort "Typesense is not configured (set TYPESENSE_HOST and TYPESENSE_API_KEY)." unless ProductSearchIndex.enabled?

    count = ProductSearchIndex.reindex!
    puts "Indexed #{count} products into #{ProductSearchIndex.collection_name}."
  end
end
