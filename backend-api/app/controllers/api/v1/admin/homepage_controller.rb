# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The homepage sections below the banners, edited as one ordered list
      # (Admin › Online store › Homepage). Saving replaces the whole list.
      class HomepageController < ApplicationController
        include ResponseRenderingConcern

        MAX_SECTIONS = 12

        before_action :require_store_team!

        # GET /api/v1/admin/homepage
        # The store's sections, or the defaults (unsaved, with is_default) if it has none yet.
        def show
          render_success(payload)
        end

        # PUT /api/v1/admin/homepage  { sections: [{ kind, title, subtitle, settings, is_active }, ...] }
        def update
          entries = Array(params[:sections])
          if entries.size > MAX_SECTIONS
            return render_error("common.validation_error", "The homepage can have up to #{MAX_SECTIONS} sections", :unprocessable_entity)
          end

          before = summary(HomepageSection.for_store(current_store.id))
          sections = entries.each_with_index.map do |entry, index|
            HomepageSection.new(section_attributes(entry).merge(org_id: current_store.id, position: index))
          end

          invalid = sections.each_with_index.reject { |section, _| section.valid? }
          if invalid.any?
            section, index = invalid.first
            label = section.title.presence || HomepageSection::KINDS.fetch(section.kind, "Section")
            return render_error("common.validation_error", "Section #{index + 1} (#{label}): #{section.errors.full_messages.to_sentence}", :unprocessable_entity)
          end

          HomepageSection.transaction do
            HomepageSection.where(org_id: current_store.id).delete_all
            sections.each(&:save!)
            changes = ActivityEvent.diff({ "sections" => before }, { "sections" => summary(sections) })
            ActivityEvent.record!(action: "homepage.updated", actor: current_user, subject: current_store, store: current_store, changes: changes) if changes.any?
          end
          render_success(payload, "common.updated", "Homepage saved")
        end

        private

        def section_attributes(entry)
          entry = entry.respond_to?(:permit) ? entry : ActionController::Parameters.new(entry)
          permitted = entry.permit(:kind, :title, :subtitle, :is_active, settings: [:collection_id, :limit, :button_label, :link_url, { items: [:icon, :title, :text] }])
          attributes = permitted.to_h
          attributes["settings"] = (attributes["settings"] || {}).to_h
          attributes["settings"]["collection_id"] = attributes["settings"]["collection_id"].to_i if attributes["settings"]["collection_id"].present?
          attributes["settings"]["limit"] = attributes["settings"]["limit"].to_i if attributes["settings"]["limit"].present?
          attributes["is_active"] = true unless attributes.key?("is_active")
          attributes
        end

        # One line per section for the activity log, e.g. "New arrivals (8 products)".
        def summary(sections)
          sections.map do |section|
            label = [HomepageSection::KINDS[section.kind], section.title.presence].compact.uniq.join(": ")
            section.is_active ? label : "#{label} (hidden)"
          end
        end

        def payload
          sections = HomepageSection.for_store(current_store.id)
          {
            sections: sections.map { |section| HomepageSectionBlueprint.render_as_hash(section) },
            is_default: sections.none?(&:persisted?),
            kinds: HomepageSection::KINDS,
            feature_icons: HomepageSection::FEATURE_ICONS,
            product_limits: { min: HomepageSection::PRODUCT_LIMITS.min, max: HomepageSection::PRODUCT_LIMITS.max },
            collections: Collection.where(org_id: current_store.id).order(:name).map { |c| { id: c.id, name: c.name, is_active: c.is_active } },
          }
        end
      end
    end
  end
end
