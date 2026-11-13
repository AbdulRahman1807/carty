# app/controllers/api/v1/storefronts_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class StorefrontsController < ApplicationController
      allow_unauthenticated_access only: [:show]

      before_action :require_store_for_public_show, only: [:show]
      before_action :authorize_store_admin!, only: [:admin_show, :update, :publish, :unpublish]

      # GET /api/v1/storefront/config
      def show
        org = Current.store || Organization.current_store
        is_store_admin = current_user.present? && current_user.admin? && current_user.org_id == org.id
        if org.draft? && !is_store_admin
          return render json: {
            success: false,
            error: "Store is currently in draft mode and not open to the public"
          }, status: :forbidden
        end

        render json: {
          success: true,
          data: {
            organization: {
              id: org.id,
              name: org.name,
              slug: org.slug,
              status: org.status
            },
            storefront_config: org.public_storefront_config
          }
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
              is_active: org.is_active
            },
            storefront_config: org.effective_storefront_config,
            business_settings: org.effective_business_settings,
            tax_registration: tax_registration_for(org)
          }
        }, status: :ok
      end

      # PATCH/PUT /api/v1/admin/storefront/config
      def update
        org = Current.store || Organization.current_store

        # The visual theme is maintained in the repo (config/themes, store:apply_theme), not
        # from the admin panel, so a client can't break the store's design by accident.
        theme_keys = params[:storefront_config].respond_to?(:keys) ? (params[:storefront_config].keys.map(&:to_s) & StoreTheme::KEYS) : []
        if theme_keys.any?
          return render json: {
            success: false,
            error: "The store's theme (#{theme_keys.join(', ')}) is managed by its developer and can't be changed here.",
          }, status: :unprocessable_entity
        end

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

        if params[:status].present?
          new_status = params[:status].to_s.strip.downcase
          if Organization::STATUSES.include?(new_status)
            org.status = new_status
          else
            return render json: {
              success: false,
              errors: ["Invalid status '#{new_status}'. Allowed: #{Organization::STATUSES.join(', ')}"]
            }, status: :unprocessable_entity
          end
        end

        if org.save
          render json: {
            success: true,
            message: "Storefront configuration updated successfully",
            data: {
              organization: {
                id: org.id,
                name: org.name,
                slug: org.slug,
                status: org.status,
                is_active: org.is_active
              },
              storefront_config: org.effective_storefront_config,
              business_settings: org.effective_business_settings,
              tax_registration: tax_registration_for(org)
            }
          }, status: :ok
        else
          render json: {
            success: false,
            errors: org.errors.full_messages
          }, status: :unprocessable_entity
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
            missing_fields: missing
          }, status: :unprocessable_entity
        end

        org.publish!
        render json: {
          success: true,
          message: "Store '#{org.name}' is now published and live to the public",
          data: {
            organization: {
              id: org.id,
              name: org.name,
              slug: org.slug,
              status: org.status,
              is_active: org.is_active
            }
          }
        }, status: :ok
      end

      # POST /api/v1/admin/storefront/unpublish
      def unpublish
        org = Current.store || Organization.current_store
        org.unpublish!
        render json: {
          success: true,
          message: "Store '#{org.name}' has been unpublished and returned to draft mode",
          data: {
            organization: {
              id: org.id,
              name: org.name,
              slug: org.slug,
              status: org.status,
              is_active: org.is_active
            }
          }
        }, status: :ok
      end

      private

      def require_store_for_public_show
        # No-op in single-store deployment
      end

      def authorize_store_admin!
        target_org = Current.store || Organization.current_store
        unless current_user.present? && current_user.admin? && current_user.org_id == target_org.id
          render json: { success: false, error: "Forbidden: You are not authorized to configure this store" }, status: :forbidden
          return
        end

        # Privileged actions (publishing and unpublishing live store) require verified email ownership
        if action_name.in?(%w[publish unpublish]) && !current_user.email_verified?
          render json: {
            success: false,
            error: "Email verification required before publishing this storefront"
          }, status: :forbidden
          return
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
        params.require(:storefront_config).permit(
          :store_name,
          :tagline,
          :description,
          :logo_url,
          :favicon_url,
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
              :address
            ]
          ],
          social_links: [:facebook, :twitter, :instagram, :linkedin],
          navigation: [:label, :path],
          footer: [
            :about_text,
            :copyright_text,
            quick_links: [:label, :path],
            customer_service_links: [:label, :path]
          ]
        )
      end

      def business_settings_params
        params.require(:business_settings).permit(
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
          order_notification_emails: []
        )
      end
    end
  end
end
