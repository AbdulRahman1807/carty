# app/controllers/api/v1/storefronts_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class StorefrontsController < ApplicationController
      include UploadedImages
      allow_unauthenticated_access only: [:show]

      before_action :require_store_for_public_show, only: [:show]
      before_action :authorize_store_owner!, only: [:admin_show, :update, :publish, :unpublish, :attach_branding, :remove_branding]

      # Smallest acceptable upload, in pixels on the shorter side.
      BRANDING_MIN_SIZE = { "logo" => 32, "favicon" => 48 }.freeze

      # GET /api/v1/storefront/config
      def show
        org = Current.store || Organization.current_store
        is_store_admin = current_user.present? && current_user.store_team_of?(org)
        if org.draft? && !is_store_admin
          # Closed to the public: only enough to show a branded "coming soon" page.
          return render json: {
            success: false,
            error: "Store is currently in draft mode and not open to the public",
            data: {
              organization: { id: org.id, name: org.name, slug: org.slug, status: org.status },
              storefront_config: org.coming_soon_storefront_config,
            },
          }, status: :forbidden
        end

        render json: {
          success: true,
          data: {
            organization: {
              id: org.id,
              name: org.name,
              slug: org.slug,
              status: org.status,
            },
            storefront_config: org.public_storefront_config,
          },
        }, status: :ok
      end

      # GET /api/v1/admin/storefront/config
      def admin_show
        org = Current.store || Organization.current_store
        render json: {
          success: true,
          data: {
            organization: {
              id: org.id,
              name: org.name,
              slug: org.slug,
              status: org.status,
              is_active: org.is_active,
            },
            storefront_config: org.effective_storefront_config,
            business_settings: org.effective_business_settings,
            tax_registration: tax_registration_for(org),
            branding: branding_for(org),
          },
        }, status: :ok
      end

      # PUT /api/v1/admin/storefront/logo|favicon  (multipart: file)
      # Replaces the store's logo or favicon with an uploaded image (JPEG, PNG, WebP, GIF or AVIF; no SVG).
      def attach_branding
        org = Current.store || Organization.current_store
        asset = params[:asset]
        upload, error = prepare_image_upload(params[:file], min_size: BRANDING_MIN_SIZE.fetch(asset), label: asset,
                                                            size_hint: ("512 × 512 works best" if asset == "favicon"))
        return branding_error(error) if error

        attachment = branding_attachment(org, asset)
        previous = attachment.attached? ? attachment.filename.to_s : nil
        Organization.transaction do
          attachment.attach(upload)
          ActivityEvent.record!(action: "settings.updated", actor: current_user, subject: org, store: org,
                                changes: { "storefront_config.#{asset}" => { "from" => previous, "to" => upload[:filename] } })
        end
        render json: { success: true, message: "#{asset.capitalize} updated", data: { branding: branding_for(org.reload) } }, status: :ok
      end

      # DELETE /api/v1/admin/storefront/logo|favicon
      def remove_branding
        org = Current.store || Organization.current_store
        attachment = branding_attachment(org, params[:asset])
        if attachment.attached?
          previous = attachment.filename.to_s
          Organization.transaction do
            attachment.purge_later
            ActivityEvent.record!(action: "settings.updated", actor: current_user, subject: org, store: org,
                                  changes: { "storefront_config.#{params[:asset]}" => { "from" => previous, "to" => nil } })
          end
        end
        render json: { success: true, message: "#{params[:asset].capitalize} removed", data: { branding: branding_for(org.reload) } }, status: :ok # rubocop:disable Rails/StrongParametersExpect -- a route segment checked above
      end

      # PATCH/PUT /api/v1/admin/storefront/config
      def update
        org = Current.store || Organization.current_store

        # The visual theme is maintained in the repo (config/themes, store:apply_theme), not
        # from the admin panel, so a client can't break the store's design by accident.
        # Only the key names are read, to refuse theme changes; nothing here is saved.
        theme_keys = params[:storefront_config].respond_to?(:keys) ? (params[:storefront_config].keys.map(&:to_s) & StoreTheme::KEYS) : [] # rubocop:disable Rails/StrongParametersExpect -- key names only
        if theme_keys.any?
          return render json: {
            success: false,
            error: "The store's theme (#{theme_keys.join(', ')}) is managed by its developer and can't be changed here.",
          }, status: :unprocessable_content
        end

        before = settings_snapshot(org)

        if params[:storefront_config].present?
          new_config = org.storefront_config.is_a?(Hash) ? org.storefront_config.deep_dup : {}
          new_config.deep_merge!(storefront_config_params.to_h)
          org.storefront_config = new_config
        end

        if params[:business_settings].present?
          new_biz = org.business_settings.is_a?(Hash) ? org.business_settings.deep_dup : {}
          new_biz.deep_merge!(business_settings_params.to_h)
          org.business_settings = new_biz
        end

        if params[:name].present?
          org.name = params[:name].to_s.strip
        end

        # Going live has its own endpoints (publish/unpublish), which check the legal disclosures.
        if params.key?(:status)
          return render json: {
            success: false,
            errors: ["The store's status can't be changed here. Use publish or unpublish."],
          }, status: :unprocessable_content
        end

        saved = Organization.transaction do
          next false unless org.save

          changes = ActivityEvent.diff(before, settings_snapshot(org))
          ActivityEvent.record!(action: "settings.updated", actor: current_user, subject: org, store: org, changes: changes) if changes.any?
          true
        end

        if saved
          render json: {
            success: true,
            message: "Storefront configuration updated successfully",
            data: {
              organization: {
                id: org.id,
                name: org.name,
                slug: org.slug,
                status: org.status,
                is_active: org.is_active,
              },
              storefront_config: org.effective_storefront_config,
              business_settings: org.effective_business_settings,
              tax_registration: tax_registration_for(org),
              branding: branding_for(org),
            },
          }, status: :ok
        else
          render json: {
            success: false,
            errors: org.errors.full_messages,
          }, status: :unprocessable_content
        end
      end

      # POST /api/v1/admin/storefront/publish
      def publish
        org = Current.store || Organization.current_store

        unless org.legal_disclosures_configured?
          missing = org.missing_legal_disclosures
          return render json: {
            success: false,
            error: "Merchant legal disclosures required before publishing storefront. Missing: #{missing.join(', ')}",
            missing_fields: missing,
          }, status: :unprocessable_content
        end

        Organization.transaction do
          was_published = org.published?
          org.publish!
          ActivityEvent.record!(action: "store.published", actor: current_user, subject: org, store: org) unless was_published
        end
        render json: {
          success: true,
          message: "Store '#{org.name}' is now published and live to the public",
          data: {
            organization: {
              id: org.id,
              name: org.name,
              slug: org.slug,
              status: org.status,
              is_active: org.is_active,
            },
          },
        }, status: :ok
      end

      # POST /api/v1/admin/storefront/unpublish
      def unpublish
        org = Current.store || Organization.current_store
        Organization.transaction do
          was_draft = org.draft?
          org.unpublish!
          ActivityEvent.record!(action: "store.unpublished", actor: current_user, subject: org, store: org) unless was_draft
        end
        render json: {
          success: true,
          message: "Store '#{org.name}' has been unpublished and returned to draft mode",
          data: {
            organization: {
              id: org.id,
              name: org.name,
              slug: org.slug,
              status: org.status,
              is_active: org.is_active,
            },
          },
        }, status: :ok
      end

      private

      # The uploaded logo and favicon, for the settings page (nil when not uploaded).
      def branding_for(org)
        {
          logo: org.logo.attached? ? org.logo_image.merge(filename: org.logo.filename.to_s) : nil,
          favicon: org.favicon.attached? ? { url: org.favicon_urls[:large], filename: org.favicon.filename.to_s } : nil,
        }
      end

      # The route only allows "logo" and "favicon".
      def branding_attachment(org, asset)
        asset == "favicon" ? org.favicon : org.logo
      end

      def branding_error(message)
        render json: { success: false, error: message }, status: :unprocessable_content
      end

      # What the activity log compares before and after a settings change: the values the store
      # actually uses (defaults included), so saving the whole form only logs what changed.
      def settings_snapshot(org)
        {
          "name" => org.name,
          "storefront_config" => org.effective_storefront_config.except(*StoreTheme::KEYS),
          "business_settings" => org.effective_business_settings,
        }
      end

      def require_store_for_public_show
        # No-op in single-store deployment
      end

      def authorize_store_owner!
        # Settings, legal details and going live are the owner's decisions.
        unless store_owner?
          render json: { success: false, error: "Forbidden: only the store owner can configure this store" }, status: :forbidden
          return
        end

        # Privileged actions (publishing and unpublishing live store) require verified email ownership
        if action_name.in?(%w[publish unpublish]) && !current_user.email_verified?
          render json: {
            success: false,
            error: "Email verification required before publishing this storefront",
          }, status: :forbidden
          nil
        end
      end

      # Where the GST state comes from (so the admin can show it read-only when the GSTIN decides
      # it) and which document prefixes are locked for the current financial year.
      def tax_registration_for(org)
        configured = org.business_settings.is_a?(Hash) ? org.business_settings["gst_state"].presence : nil
        fiscal_year = InvoiceSequence.fiscal_year_for(Time.current)
        locked = InvoiceSequence.where(org_id: org.id, fiscal_year: fiscal_year).where("last_number > 0").pluck(:document_type)
        {
          status: GstCalculator.registration_status(org).to_s,
          seller_state: GstCalculator.seller_state(org),
          gstin_state: GstCalculator.gstin_state(org),
          source: if configured then "gst_state" elsif GstCalculator.gstin_state(org) then "gstin" end,
          fiscal_year: fiscal_year,
          locked_prefixes: InvoiceSequence::DOCUMENT_TYPES.select { |type, _| locked.include?(type) }.map { |_, c| c[:setting] },
        }
      end

      def storefront_config_params
        params.expect(storefront_config: [
          :store_name,
          :tagline,
          :description,
          contact: [:email, :phone, :address],
          legal: [
            :legal_entity_name,
            :entity_structure,
            :registration_number,
            :gstin,
            :gst_exempt,
            :registered_address,
            :customer_support_email,
            :customer_support_phone,
            grievance_officer: [
              :name,
              :designation,
              :email,
              :phone,
              :address,
            ],
          ],
          social_links: [:facebook, :twitter, :instagram, :linkedin],
          # Lists of links ({ label, path } each).
          navigation: [[:label, :path]],
          footer: [
            :about_text,
            :copyright_text,
            quick_links: [[:label, :path]],
            customer_service_links: [[:label, :path]],
          ],
        ])
      end

      def business_settings_params
        params.expect(business_settings: [
          :shipping_flat_rate,
          :free_shipping_threshold,
          :remote_surcharge,
          :tax_rate,
          :prices_include_tax,
          :gst_state,
          :shipping_tax_method,
          :invoice_prefix,
          :credit_note_prefix,
          :auto_refund_duplicate_payments,
          :return_window_days,
          :cod_enabled,
          :cod_max_order_value,
          :review_requests_enabled,
          :standard_delivery_days,
          :remote_delivery_days,
          order_notification_emails: [],
          unserviceable_pincodes: [],
        ])
      end
    end
  end
end
