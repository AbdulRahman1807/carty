# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The store team (owners and staff), managed by owners. See TeamMembershipService.
      class TeamMembersController < ApplicationController
        include ResponseRenderingConcern

        before_action :require_owner!
        before_action :set_member, only: [:update, :destroy, :resend_invitation]

        # GET /api/v1/admin/team_members
        def index
          members = team_scope.order(Arel.sql("CASE users.role WHEN 'owner' THEN 0 ELSE 1 END"), :created_at)
          render_success({ data: members.map { |member| member_json(member) } })
        end

        # POST /api/v1/admin/team_members  { team_member: { email_address, name, role } }
        def create
          member = TeamMembershipService.invite!(
            store: current_store,
            by: current_user,
            email: member_attribute(:email_address),
            name: member_attribute(:name),
            role: member_attribute(:role)
          )
          render_success(member_json(member), "common.created", "Invitation sent to #{member.email_address}", :created)
        rescue TeamMembershipService::TeamError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end

        # PATCH /api/v1/admin/team_members/:id  { team_member: { role } }
        def update
          member = TeamMembershipService.change_role!(member: @member, role: member_attribute(:role), by: current_user)
          render_success(member_json(member), "common.updated", "#{member.name.presence || member.email_address} is now #{member.role}")
        rescue TeamMembershipService::TeamError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end

        # DELETE /api/v1/admin/team_members/:id
        def destroy
          member = TeamMembershipService.remove!(member: @member, by: current_user)
          render_success(nil, "common.deleted", "#{member.name.presence || member.email_address} no longer has access to the admin panel")
        rescue TeamMembershipService::TeamError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end

        # POST /api/v1/admin/team_members/:id/resend_invitation
        def resend_invitation
          member = TeamMembershipService.resend_invitation!(member: @member, by: current_user)
          render_success(member_json(member), "common.success", "Invitation sent again to #{member.email_address}")
        rescue TeamMembershipService::TeamError => e
          render_error("common.operation_failed", e.message, e.status_code)
        end

        private

        def team_scope
          User.active.store_team.where(org_id: current_store.id)
        end

        def set_member
          @member = team_scope.find_by(id: params[:id])
          render_error("common.not_found", "Team member not found", :not_found) unless @member
        end

        # Read one by one and handed to TeamMembershipService, never mass-assigned.
        def member_attribute(name)
          value = params.dig(:team_member, name)
          value if value.is_a?(String)
        end

        def member_json(member)
          {
            id: member.id,
            name: member.name,
            email_address: member.email_address,
            role: member.role,
            status: invitation_status(member),
            invited_at: member.invited_at,
            invitation_accepted_at: member.invitation_accepted_at,
            created_at: member.created_at,
            is_current_user: member.id == current_user.id,
          }
        end

        def invitation_status(member)
          return "active" unless member.invitation_pending?

          member.invited_at < User::INVITATION_TTL.ago ? "invitation_expired" : "invited"
        end
      end
    end
  end
end
