# The sessions table came with the Rails login generator. Carty signs people in with JWTs backed
# by user_sessions; nothing ever wrote to sessions, and the Action Cable connection that read it
# is gone with Action Cable itself.
class DropUnusedSessions < ActiveRecord::Migration[8.0]
  def change
    drop_table :sessions do |t|
      t.references :user, null: false, foreign_key: true
      t.string :ip_address
      t.string :user_agent
      t.timestamps
    end
  end
end
