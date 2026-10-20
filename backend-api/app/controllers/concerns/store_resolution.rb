# frozen_string_literal: true

# app/controllers/concerns/store_resolution.rb
# Single-store deployment context. Resolves the store configuration for this deployment.
# Supports preview parameters for draft storefront previews by authenticated administrators.
module StoreResolution
  extend ActiveSupport::Concern

  included do
    before_action :resolve_store!
  end

  class_methods do
    def allow_unresolved_store(**options)
      # Retained for controller interface compatibility
    end
    alias_method :allow_unresolved_tenant, :allow_unresolved_store
  end

  private

  def resolve_store!
    preview_slug = params[:preview_store_slug].presence ||
                   params[:preview_tenant_slug].presence ||
                   request.headers["X-Preview-Store-Slug"].presence ||
                   request.headers["X-Preview-Tenant-Slug"].presence
    explicit_slug = preview_slug ||
                    params[:store_slug].presence ||
                    params[:tenant_slug].presence ||
                    request.headers["X-Store-Slug"].presence ||
                    request.headers["X-Tenant-Slug"].presence

    if explicit_slug.present?
      cleaned = explicit_slug.to_s.strip.downcase
      store = Organization.find_by(slug: cleaned)
      if store.nil?
        return render json: { success: false, error: "Store not found or inactive" }, status: :not_found
      elsif !store.is_active?
        return render json: { success: false, error: "Store is currently inactive" }, status: :forbidden
      elsif store.draft?
        if preview_slug.present?
          # Previewing draft store requires an authorized admin of this store
          unless current_user&.admin? && current_user&.org_id == store.id
            return render json: { success: false, error: "Store not found or inactive" }, status: :not_found
          end
        else
          return render json: { success: false, error: "Store is currently in draft mode and not open to the public" }, status: :forbidden
        end
      end
      Current.store = store
    else
      Current.store = Organization.current_store
    end
  end

  def current_store
    Current.store
  end

  alias_method :resolve_tenant!, :resolve_store!
end

TenantResolution = StoreResolution
