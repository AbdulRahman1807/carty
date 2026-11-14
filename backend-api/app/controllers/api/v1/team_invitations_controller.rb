# frozen_string_literal: true

module Api
  module V1
    # The link in a team invitation email (TeamMailer#invitation): shows who the invitation is
    # for, then lets the invited person choose their password. See TeamMembershipService.
    class TeamInvitationsController < ApplicationController
      include ResponseRenderingConcern

      allow_unauthenticated_access

      INVALID_LINK = "This invitation link is invalid or has expired. Ask the store owner to send a new one."

      # GET /api/v1/team_invitations/:token
      def show
        member = TeamMembershipService.find_invited(params[:token])
        return render_error("common.not_found", INVALID_LINK, :not_found) unless member

        render_success(
          {
            email_address: member.email_address,
            name: member.name,
            role: member.role,
            store_name: member.organization&.name,
          }
        )
      end

      # PATCH/PUT /api/v1/team_invitations/:token  { password, password_confirmation, name }
      def update
        member = TeamMembershipService.accept_invitation!(
          token: params[:token],
          password: params[:password],
          password_confirmation: params[:password_confirmation],
          name: params[:name]
        )
        render_success({ email_address: member.email_address }, "common.success", "Your account is ready. Sign in to continue.")
      rescue TeamMembershipService::TeamError => e
        render_error("common.operation_failed", e.message, e.status_code)
      end
    end
  end
end
