# frozen_string_literal: true

module Api
  module V1
    module Admin
      # Homepage hero banners, managed by the store team (Admin › Online store › Banners).
      # Created and updated as multipart forms because they carry images.
      class BannersController < ApplicationController
        include ResponseRenderingConcern
        include UploadedImages

        AUDITED = %w[title subtitle button_label link_url starts_at ends_at is_active].freeze
        MIN_WIDTH = { image: 640, mobile_image: 360 }.freeze

        before_action :require_store_team!
        before_action :set_banner, only: [:update, :destroy]

        # GET /api/v1/admin/banners
        def index
          render_success({ data: BannerBlueprint.render_as_hash(scope.ordered.with_attached_image.with_attached_mobile_image, view: :admin) })
        end

        # POST /api/v1/admin/banners
        def create
          banner = Banner.new(banner_attributes.merge(org_id: current_store.id, position: (scope.maximum(:position) || -1) + 1))
          save_banner(banner, action: "banner.created", status: :created)
        end

        # PATCH /api/v1/admin/banners/:id
        def update
          before = audit_snapshot(@banner)
          @banner.assign_attributes(banner_attributes)
          save_banner(@banner, action: "banner.updated", status: :ok, before: before)
        end

        # DELETE /api/v1/admin/banners/:id
        def destroy
          Banner.transaction do
            ActivityEvent.record!(action: "banner.deleted", actor: current_user, subject: @banner, store: current_store,
                                  metadata: { title: @banner.title })
            @banner.destroy!
          end
          render_success(nil, "common.deleted", "Banner removed")
        end

        # PUT /api/v1/admin/banners/reorder  { ids: [3, 1, 2] }
        def reorder
          ids = Array(params[:ids]).map(&:to_i)
          banners = scope.where(id: ids).index_by(&:id)
          return render_error("common.validation_error", "Send every banner's id once, in the new order", :unprocessable_entity) unless banners.size == ids.uniq.size && ids.size == scope.count

          Banner.transaction do
            ids.each_with_index { |id, index| banners[id].update!(position: index) }
            ActivityEvent.record!(action: "banner.updated", actor: current_user, subject: current_store, store: current_store,
                                  metadata: { order: ids.map { |id| banners[id].title } })
          end
          render_success({ data: BannerBlueprint.render_as_hash(scope.ordered.with_attached_image.with_attached_mobile_image, view: :admin) })
        end

        private

        def scope
          Banner.where(org_id: current_store.id)
        end

        def set_banner
          @banner = scope.find_by(id: params[:id])
          render_error("common.not_found", "Banner not found", :not_found) unless @banner
        end

        def banner_params
          params.require(:banner).permit(:title, :subtitle, :button_label, :link_url, :starts_at, :ends_at, :is_active,
                                         :image, :mobile_image, :remove_mobile_image)
        end

        def banner_attributes
          banner_params.except(:image, :mobile_image, :remove_mobile_image).to_h
        end

        def save_banner(banner, action:, status:, before: {})
          uploads = {}
          MIN_WIDTH.each do |name, min_size|
            next if banner_params[name].blank?

            uploads[name], error = prepare_image_upload(banner_params[name], min_size: min_size, label: name == :image ? "banner image" : "phone image")
            return render_image_error(error) if error
          end

          saved = Banner.transaction do
            banner.image.attach(uploads[:image]) if uploads[:image]
            banner.mobile_image.attach(uploads[:mobile_image]) if uploads[:mobile_image]
            raise ActiveRecord::Rollback unless banner.save

            banner.mobile_image.purge_later if uploads[:mobile_image].nil? && ActiveModel::Type::Boolean.new.cast(banner_params[:remove_mobile_image]) && banner.mobile_image.attached?
            changes = ActivityEvent.diff(before, audit_snapshot(banner))
            changes["image"] = { "from" => nil, "to" => uploads[:image][:filename] } if uploads[:image] && action == "banner.updated"
            if action == "banner.created" || changes.any? || uploads.any?
              ActivityEvent.record!(action: action, actor: current_user, subject: banner, store: current_store, changes: changes)
            end
            true
          end

          if saved
            render_success(BannerBlueprint.render_as_hash(banner.reload, view: :admin), status == :created ? "common.created" : "common.updated", nil, status)
          else
            handle_response(banner)
          end
        end

        def audit_snapshot(banner)
          banner.attributes.slice(*AUDITED).transform_values { |value| value.respond_to?(:iso8601) ? value.iso8601 : value }
        end
      end
    end
  end
end
