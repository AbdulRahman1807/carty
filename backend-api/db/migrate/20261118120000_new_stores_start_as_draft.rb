# A store is created closed to the public and opens only when its owner publishes it. Existing
# stores keep their current status.
class NewStoresStartAsDraft < ActiveRecord::Migration[8.0]
  def change
    change_column_default :organizations, :status, from: "published", to: "draft"
  end
end
