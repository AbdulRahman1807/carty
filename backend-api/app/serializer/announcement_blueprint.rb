# frozen_string_literal: true

class AnnouncementBlueprint < Blueprinter::Base
  identifier :id

  fields :message, :link_label, :link_url

  view :admin do
    fields :starts_at, :ends_at, :is_active, :updated_at

    field(:status) { |record| record.schedule_status }
  end
end
