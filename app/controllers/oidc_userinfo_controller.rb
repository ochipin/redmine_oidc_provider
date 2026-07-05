# frozen_string_literal: true

# OIDC userinfo endpoint. Requires a valid bearer access token (the one the RP
# obtained from the token endpoint). Returns the user's claims as JSON.
#
# Notes:
#   * Token validation reuses Redmine core's Doorkeeper — we do NOT re-implement
#     it. Doorkeeper::OAuth::Token.authenticate reads the Bearer header and
#     resolves the stored access token.
#   * CORS is OFF by default. Server-to-server RPs (Forgejo/Grafana/Wazuh/
#     RunDeck backends) never send a CORS preflight, so no wildcard is exposed.
#     Only browser-based SPA RPs need it; add their exact origins to
#     OIDC_CORS_ORIGINS and they are echoed back per-origin (never `*`).
class OidcUserinfoController < ActionController::Base
  before_action :set_cors_headers

  def show
    token = Doorkeeper::OAuth::Token.authenticate(request, :from_bearer_authorization)

    unless token&.accessible?
      render json: { error: 'invalid_token' }, status: :unauthorized
      return
    end

    user = User.active.find_by(id: token.resource_owner_id)
    unless user
      render json: { error: 'invalid_token' }, status: :unauthorized
      return
    end

    scopes = token.scopes.to_a
    render json: RedmineOidcProvider::Config.claims_for(user, scopes)
  end

  # CORS preflight. Only answer affirmatively for allowlisted origins; otherwise
  # reject so an unknown browser origin cannot probe the endpoint.
  def preflight
    if cors_origin_allowed?
      head :no_content
    else
      head :forbidden
    end
  end

  private

  # Emit CORS headers ONLY when the request Origin is explicitly allowlisted.
  # No allowlist / no match => no CORS headers at all (correct for
  # server-to-server callers, and denies browser JS from other origins).
  def set_cors_headers
    origin = request.headers['Origin']
    return if origin.blank?
    return unless RedmineOidcProvider::Config.cors_origins.include?(origin)

    response.set_header('Access-Control-Allow-Origin', origin) # echo, never '*'
    response.set_header('Vary', 'Origin')
    response.set_header('Access-Control-Allow-Methods', 'GET, OPTIONS')
    response.set_header('Access-Control-Allow-Headers', 'Authorization')
  end

  def cors_origin_allowed?
    origin = request.headers['Origin']
    origin.present? && RedmineOidcProvider::Config.cors_origins.include?(origin)
  end
end
