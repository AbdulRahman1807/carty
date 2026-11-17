# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The announcement bar above the store header (Admin › Online store › Announcements).
      class AnnouncementsController < ApplicationController
        include ResponseRenderingConcern

        AUDITED = %w[message link_label link_url starts_at ends_at is_active].freeze

        before_action :require_store_team!
        before_action :set_announcement, only: [:update, :destroy]

        # GET /api/v1/admin/announcements
        def index
          announcements = scope.order(Arel.sql("COALESCE(starts_at, created_at) DESC"), id: :desc)
          current = Announcement.current(current_store.id)
          render_success({ data: AnnouncementBlueprint.render_as_hash(announcements, view: :admin), current_id: current&.id })
        end

        # POST /api/v1/admin/announcements
        def create
          announcement = Announcement.new(announcement_params.merge(org_id: current_store.id))
          save_announcement(announcement, action: "announcement.created", status: :created)
        end

        # PATCH /api/v1/admin/announcements/:id
        def update
          before = audit_snapshot(@announcement)
          @announcement.assign_attributes(announcement_params)
          save_announcement(@announcement, action: "announcement.updated", status: :ok, before: before)
        end

        # DELETE /api/v1/admin/announcements/:id
        def destroy
          Announcement.transaction do
            ActivityEvent.record!(action: "announcement.deleted", actor: current_user, subject: @announcement, store: current_store,
                                  metadata: { message: @announcement.message })
            @announcement.destroy!
          end
          render_success(nil, "common.deleted", "Announcement removed")
        end

        private

        def scope
          Announcement.where(org_id: current_store.id)
        end

        def set_announcement
          @announcement = scope.find_by(id: params[:id])
          render_error("common.not_found", "Announcement not found", :not_found) unless @announcement
        end

        def announcement_params
          params.require(:announcement).permit(:message, :link_label, :link_url, :starts_at, :ends_at, :is_active)
        end

        def save_announcement(announcement, action:, status:, before: {})
          saved = Announcement.transaction do
            raise ActiveRecord::Rollback unless announcement.save

            changes = ActivityEvent.diff(before, audit_snapshot(announcement))
            ActivityEvent.record!(action: action, actor: current_user, subject: announcement, store: current_store, changes: changes) if action == "announcement.created" || changes.any?
            true
          end

          if saved
            render_success(AnnouncementBlueprint.render_as_hash(announcement, view: :admin), status == :created ? "common.created" : "common.updated", nil, status)
          else
            handle_response(announcement)
          end
        end

        def audit_snapshot(announcement)
          announcement.attributes.slice(*AUDITED).transform_values { |value| value.respond_to?(:iso8601) ? value.iso8601 : value }
        end
      end
    end
  end
end
