# The homepage's show_* switches lived in the theme's layout settings. The team now arranges the
# homepage in Admin › Online store (homepage_sections), so the switches are removed from every
# store's saved configuration.
class RemoveHomepageLayoutToggles < ActiveRecord::Migration[8.0]
  TOGGLES = %w[show_featured_products show_new_arrivals show_categories show_promotions show_newsletter].freeze

  def up
    TOGGLES.each do |toggle|
      execute <<~SQL.squish
        UPDATE organizations SET storefront_config = storefront_config #- '{layout,#{toggle}}'
        WHERE storefront_config -> 'layout' ? '#{toggle}'
      SQL
    end
  end

  def down
    # The switches are not restored: nothing reads them any more.
  end
end
