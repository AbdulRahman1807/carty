class AddJtiToUserSessions < ActiveRecord::Migration[8.0]
  def change
    add_column :user_sessions, :jti, :string
    add_column :user_sessions, :authenticated_at, :datetime
    add_column :user_sessions, :last_refreshed_at, :datetime
    # Refresh-token rotation: the jti replaced by the latest refresh, kept briefly so
    # concurrent tabs refreshing at once are not mistaken for token theft.
    add_column :user_sessions, :previous_jti, :string
    add_column :user_sessions, :rotated_at, :datetime
    # Recently retired jtis (bounded). Presenting one after the grace window = token reuse.
    add_column :user_sessions, :retired_jtis, :string, array: true, default: [], null: false
    add_index :user_sessions, :jti, unique: true
    add_index :user_sessions, :previous_jti
    add_index :user_sessions, [:user_id, :revoked_at]
  end
end
