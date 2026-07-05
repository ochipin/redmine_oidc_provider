# frozen_string_literal: true

require 'jwt'

module RedmineOidcProvider
  # Builds and signs the OIDC ID token (a JWT, RS256) from a Doorkeeper access
  # token. The ID token is what the RP (Forgejo etc.) verifies after the token
  # exchange, so its claims and signature must line up with discovery + JWKS.
  module IdToken
    module_function

    # Returns a signed JWT string, or nil if this grant must not yield an
    # id_token: not an OIDC request (no `openid` scope), no signing key
    # configured, or the client is not on the OIDC allowlist.
    #
    # `access_token` is a Doorkeeper::AccessToken. `nonce` is the value from the
    # original authorize request, if we have it (may be nil).
    def build_for(access_token, nonce: nil)
      return nil unless access_token

      scopes = access_token.scopes.to_a
      return nil unless scopes.include?('openid')
      return nil unless RedmineOidcProvider::SigningKey.available?

      uid = access_token.application&.uid
      unless RedmineOidcProvider::Config.client_allowed?(uid)
        Rails.logger.warn(
          "[redmine_oidc_provider] id_token suppressed: client #{uid.inspect} " \
          'not in OIDC_ALLOWED_CLIENTS'
        )
        return nil
      end

      user = User.active.find_by(id: access_token.resource_owner_id)
      return nil unless user

      now = Time.now.to_i
      payload = {
        'iss' => RedmineOidcProvider::Config.issuer,
        'sub' => user.id.to_s,
        'aud' => uid,
        'exp' => now + RedmineOidcProvider::Config.id_token_ttl,
        'iat' => now
      }
      # Only include auth_time when we actually know it. Never fabricate "now"
      # for it — that would silently satisfy an RP's max_age re-auth check.
      at = auth_time_for(user)
      payload['auth_time'] = at if at
      payload['nonce'] = nonce if nonce.present?

      # Include profile/email claims matching the granted scopes, so clients
      # that read them straight from the ID token (rather than calling userinfo)
      # still get what they need.
      profile_email = RedmineOidcProvider::Config.claims_for(user, scopes)
      profile_email.delete('sub') # already set above
      payload.merge!(profile_email)

      headers = { 'kid' => RedmineOidcProvider::SigningKey.kid }
      JWT.encode(payload, RedmineOidcProvider::SigningKey.private_key, 'RS256', headers)
    end

    # auth_time is used by RPs for max_age / re-auth enforcement, so it must
    # reflect a real authentication time. We use last_login_on when present.
    # When it is nil we must NOT claim "now" (that would silently satisfy any
    # max_age check); omit auth_time instead by returning nil, and the caller's
    # payload will simply not carry a misleading value.
    #
    # (Returning nil here keeps the key present with a null value; if you prefer
    # to drop the key entirely, delete it in build_for when this is nil.)
    def auth_time_for(user)
      user.last_login_on&.to_i
    end
  end
end
