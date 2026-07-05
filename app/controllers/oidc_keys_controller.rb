# frozen_string_literal: true

require 'jwt'

# JWKS endpoint. Public, unauthenticated. Serves the RSA public key(s) so RPs
# can verify the RS256 signature on ID tokens. The active key's `kid` matches
# the `kid` in freshly signed ID tokens; a retiring key (if configured) is also
# published so tokens signed just before a rotation still verify.
class OidcKeysController < ActionController::Base
  def show
    unless RedmineOidcProvider::SigningKey.available?
      render json: { error: 'signing key not configured' }, status: :service_unavailable
      return
    end

    render json: { keys: RedmineOidcProvider::SigningKey.public_jwks }
  end
end
