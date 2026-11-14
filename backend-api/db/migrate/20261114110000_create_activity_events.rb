# An append-only record of sensitive actions in the admin panel: who changed which setting
# from what to what, team changes, publishing, and money moved by hand. Actor details are
# copied at the time of the action so the entry still reads correctly after the account changes.
class CreateActivityEvents < ActiveRecord::Migration[8.0]
  def change
    create_table :activity_events do |t|
      t.bigint :org_id, null: false
      t.references :actor, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :actor_name
      t.string :actor_email
      t.string :actor_role
      t.string :action, null: false
      t.string :subject_type
      t.bigint :subject_id
      t.string :subject_label
      t.jsonb :changes_made, null: false, default: {}
      t.jsonb :metadata, null: false, default: {}
      t.string :ip_address
      t.string :request_id
      t.datetime :created_at, null: false
    end

    add_foreign_key :activity_events, :organizations, column: :org_id
    add_index :activity_events, [:org_id, :created_at]
    add_index :activity_events, [:org_id, :action, :created_at]
    add_index :activity_events, [:subject_type, :subject_id]
  end
end
