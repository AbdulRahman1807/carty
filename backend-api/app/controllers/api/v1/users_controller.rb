module Api
  module V1
    class UsersController < ApplicationController
      include Paginatable
      include Authorization
      include Crudable

      load_and_authorize_resource

      # 🔥 IMPORTANT: Skip Crudable's set_resource for :me
      skip_before_action :set_resource, only: [:me]
      skip_load_and_authorize_resource only: [:me]


      # -----------------------------------
      # GET /api/v1/users
      # -----------------------------------
      # The store team sees customer accounts (and their own); everyone else only their own.
      # ?role=customer lists customers only (the admin Customers page); ?q= searches name,
      # email and phone.
      def index
        scope = scoped_collection.accessible_by(current_ability, :read).active.without_guest_checkout
        scope = scope.where(role: params[:role]) if User.roles.key?(params[:role].to_s)
        if params[:q].present?
          term = "%#{User.sanitize_sql_like(params[:q].to_s.strip)}%"
          scope = scope.where("users.name ILIKE :term OR users.email_address ILIKE :term OR users.phone_number ILIKE :term", term: term)
        end
        users = paginate(scope.order(created_at: :desc))

        render_success(
          users_response(users),
          success_response_key
        )
      end

      # -----------------------------------
      # GET /api/v1/me
      # -----------------------------------
      def me
        return render_unauthorized unless current_user
        authorize! :read, current_user

        render_success(
          UserBlueprint.render_as_json(current_user),
          success_response_key
        )
      end

      # -----------------------------------
      # DELETE /api/v1/users/:id
      # -----------------------------------
      # Only the owner may delete a customer. The account is anonymized, as when customers delete
      # their own: orders stay for tax records with the personal details removed. The log entry
      # is written after, so it names no one.
      def destroy
        if @resource.anonymize_account!
          ActivityEvent.record!(action: "customer.deleted", actor: current_user, subject: @resource,
                                store: current_store, metadata: { customer_id: @resource.id })
          render_success(nil, delete_response_key)
        else
          render_error("common.operation_failed", @resource.errors.full_messages.join(", "), :unprocessable_entity)
        end
      end

      # show and update inherited from Crudable. Accounts are created by signing up,
      # checking out or (for the team) by invitation, never with a password set by someone else.

      private

      # --------------------
      # Model
      # --------------------
      def model_class
        User
      end

      # --------------------
      # Strong params
      # --------------------
      # Email, password and role are never changed for someone else: customers change their own
      # through the account endpoints, and roles go through Admin::TeamMembersController.
      def resource_params
        params.expect(user: [:name, :phone_number])
      end

      # --------------------
      # Query scope
      # --------------------
      def scoped_collection
        scope = model_class.all
        return scope unless current_user

        scope.where(org_id: current_store.id).without_guest_checkout
      end

      # --------------------
      # Pagination helpers
      # --------------------

      # --------------------
      # Response helpers
      # --------------------
      def users_response(users)
        {
          data: UserBlueprint.render_as_json(users),
          meta: pagination_meta(users),
        }
      end

      def pagination_meta(collection)
        {
          current_page: collection.current_page,
          per_page: collection.per_page,
          total_pages: collection.total_pages,
          total_count: collection.total_entries,
        }
      end
    end
  end
end
