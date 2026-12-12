# Stores already filter by the specification named "brand", so each one that has any gets a "Brand"
# pick list: its choices are the brands in use, with capitals and spacing variants merged into the
# most common spelling. A product's first brand row is linked to it, and takes the field's name and
# the choice's spelling. Every other row is left as it is.
class BackfillBrandProductField < ActiveRecord::Migration[8.1]
  SQUISHED = "btrim(regexp_replace(%s, '\\s+', ' ', 'g'))".freeze

  def up
    create_brand_fields
    link_brand_rows
  end

  # Nothing to undo here: rolling back the tables drops the field and the link, and the rows keep
  # their values.
  def down; end

  private

  def create_brand_fields
    execute <<~SQL.squish
      WITH brands AS (
        SELECT a.id, p.org_id, #{format(SQUISHED, 'a.value')} AS value
        FROM product_attributes a
        JOIN products p ON p.id = a.product_id
        WHERE lower(#{format(SQUISHED, 'a.key')}) = 'brand' AND #{format(SQUISHED, 'a.value')} <> ''
      ), spellings AS (
        SELECT org_id, value, count(*) AS uses, min(id) AS first_id FROM brands GROUP BY org_id, value
      ), choices AS (
        SELECT DISTINCT ON (org_id, lower(value)) org_id, value
        FROM spellings ORDER BY org_id, lower(value), uses DESC, first_id
      )
      INSERT INTO product_fields (org_id, key, label, kind, choices, filterable, all_products, position, created_at, updated_at)
      SELECT org_id, 'brand', 'Brand', 'pick_list', array_agg(value ORDER BY lower(value)), TRUE, TRUE, 0, now(), now()
      FROM choices
      WHERE NOT EXISTS (SELECT 1 FROM product_fields f WHERE f.org_id = choices.org_id AND (f.key = 'brand' OR lower(f.label) = 'brand'))
      GROUP BY org_id
    SQL
  end

  def link_brand_rows
    execute <<~SQL.squish
      UPDATE product_attributes SET product_field_id = linked.field_id, key = linked.label, value = linked.choice
      FROM (
        SELECT DISTINCT ON (a.product_id) a.id, f.id AS field_id, f.label, c.choice
        FROM product_attributes a
        JOIN products p ON p.id = a.product_id
        JOIN product_fields f ON f.org_id = p.org_id AND f.key = 'brand' AND f.kind = 'pick_list'
        CROSS JOIN LATERAL unnest(f.choices) AS c(choice)
        WHERE lower(#{format(SQUISHED, 'a.key')}) = 'brand' AND lower(c.choice) = lower(#{format(SQUISHED, 'a.value')})
          AND NOT EXISTS (SELECT 1 FROM product_attributes l WHERE l.product_id = a.product_id AND l.product_field_id = f.id)
        ORDER BY a.product_id, a.id
      ) AS linked
      WHERE product_attributes.id = linked.id
    SQL
  end
end
