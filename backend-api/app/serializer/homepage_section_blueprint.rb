# frozen_string_literal: true

# A homepage section as the admin edits it (StorefrontHome renders them for shoppers).
class HomepageSectionBlueprint < Blueprinter::Base
  identifier :id

  fields :kind, :title, :subtitle, :settings, :position, :is_active
end
