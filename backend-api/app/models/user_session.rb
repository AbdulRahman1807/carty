# Server-side record backing every issued JWT. The token carries the session's `jti`;
# a token is only honoured while its session row is not revoked and not past its
# absolute expiry. Logout, password change/reset and account deletion revoke rows,
# which makes stateless JWTs revocable.
#
# Refresh rotation with reuse detection:
#   - Every refresh replaces the session's jti; the replaced jti is retired (the last
#     RETIRED_JTI_LIMIT are remembered).
#   - Only the IMMEDIATELY previous jti gets a grace window of ROTATION_GRACE, measured from
#     the rotation (it is never extended): concurrent tabs / in-flight requests holding it may
#     still authenticate, and a refresh with it returns the CURRENT token (no new rotation,
#     no new credential).
#   - Presenting any retired jti outside that window — an older generation, or the previous
#     one after the window — is treated as token theft: the whole session is revoked.
class UserSession < ApplicationRecord
  ADMIN_ACCESS_TTL = 4.hours
  CUSTOMER_ACCESS_TTL = 24.hours
  # The browser keeps a customer's cookie until the token can no longer be refreshed, so a
  # customer back after the 24-hour token expired can still renew it through /refresh.
  CUSTOMER_COOKIE_TTL = CUSTOMER_ACCESS_TTL + JsonWebToken::MAX_REFRESH_GRACE_PERIOD
  ROTATION_GRACE = 30.seconds
  RETIRED_JTI_LIMIT = 20

  class ReuseDetected < StandardError; end

  belongs_to :user

  scope :active, -> { where(revoked_at: nil).where("expires_at > ?", Time.current) }

  # Creates a session and returns [session, token].
  def self.issue!(user, request: nil, auth_time: Time.current.to_i)
    auth_time = auth_time.to_i
    session = create!(
      user: user,
      jti: SecureRandom.uuid,
      authenticated_at: Time.zone.at(auth_time),
      ip_address: request&.remote_ip,
      user_agent: request&.user_agent.to_s.first(255).presence,
      expires_at: absolute_expiry_for(user, auth_time)
    )
    [session, session.token]
  end

  # Session for an access token: current jti, or the just-rotated jti within the grace window.
  def self.find_active_for(payload)
    return nil if payload.blank? || payload[:jti].blank?

    jti = payload[:jti].to_s
    scope = active.where(user_id: payload[:user_id])
    scope.find_by(jti: jti) ||
      scope.where(previous_jti: jti).where("rotated_at > ?", ROTATION_GRACE.ago).first
  end

  # Revokes whichever session a (possibly expired) token belongs to.
  def self.revoke_for_token!(payload)
    return if payload.blank? || payload[:jti].blank?

    jti = payload[:jti].to_s
    where(user_id: payload[:user_id]).where("jti = :j OR previous_jti = :j", j: jti).find_each(&:revoke!)
  end

  def self.revoke_all_for!(user, scrub: false)
    attrs = { revoked_at: Time.current, updated_at: Time.current }
    attrs.merge!(ip_address: nil, user_agent: nil) if scrub
    where(user_id: user.id, revoked_at: nil).update_all(attrs) # rubocop:disable Rails/SkipsModelValidations -- revokes every session in one statement
  end

  # Rotates the session behind a refresh token and returns the new access token.
  # Raises ReuseDetected (after revoking the session) when a stale rotated token is replayed.
  # Returns nil when no live session matches.
  def self.refresh!(payload)
    return nil if payload.blank? || payload[:jti].blank?

    jti = payload[:jti].to_s
    reused_session_id = nil
    token = transaction do
      session = active.lock.find_by(user_id: payload[:user_id], jti: jti)
      next session.rotate! if session

      rotated = active.lock.find_by(user_id: payload[:user_id], previous_jti: jti)
      if rotated && rotated.rotated_at.present? && rotated.rotated_at > ROTATION_GRACE.ago
        next rotated.token # concurrent refresh: hand back the current token, don't rotate again
      end

      reused = rotated || active.lock.where(user_id: payload[:user_id]).where("? = ANY(retired_jtis)", jti).first
      next nil unless reused

      reused.revoke! # committed with this transaction (raised below, after commit)
      reused_session_id = reused.id
      nil
    end

    raise ReuseDetected, "Refresh token reuse detected for session #{reused_session_id}" if reused_session_id

    token
  end

  # Admin sessions are short-lived; customer sessions live up to JsonWebToken::MAX_SESSION_LIFETIME.
  def self.absolute_expiry_for(user, auth_time)
    lifetime = user.store_team? ? ADMIN_ACCESS_TTL : JsonWebToken::MAX_SESSION_LIFETIME
    Time.zone.at(auth_time.to_i) + lifetime
  end

  def self.access_ttl_for(user)
    user.store_team? ? ADMIN_ACCESS_TTL : CUSTOMER_ACCESS_TTL
  end

  # Mints a fresh access token for this session's current jti.
  def token
    JsonWebToken.encode(
      {
        user_id: user.id,
        org_id: user.org_id,
        role: user.role,
        jti: jti,
        auth_time: authenticated_at.to_i,
      },
      [self.class.access_ttl_for(user).from_now, expires_at].min
    )
  end

  def rotate!
    now = Time.current
    update!(
      previous_jti: jti,
      retired_jtis: (Array(retired_jtis) + [jti]).last(RETIRED_JTI_LIMIT),
      jti: SecureRandom.uuid,
      rotated_at: now,
      last_refreshed_at: now
    )
    token
  end

  def revoke!
    update!(revoked_at: Time.current) if revoked_at.nil?
  end

  def active?
    revoked_at.nil? && expires_at.present? && expires_at.future?
  end
end
