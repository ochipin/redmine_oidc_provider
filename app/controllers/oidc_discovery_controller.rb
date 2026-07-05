# frozen_string_literal: true

# OIDC discovery document. Public, unauthenticated. RPs (Forgejo etc.) read this
# from the auto-discovery URL and derive the authorization/token/userinfo/jwks
# endpoints from it.
#
# Inherits from ActionController::Base (not Redmine's ApplicationController) on
# purpose: this endpoint needs no Redmine session, layout, or menu, and staying
# off ApplicationController avoids pulling in before_actions like login checks.
class OidcDiscoveryController < ActionController::Base
  def show
    render json: {
      issuer: RedmineOidcProvider::Config.issuer,
      authorization_endpoint: RedmineOidcProvider::Config.authorization_endpoint,
      token_endpoint: RedmineOidcProvider::Config.token_endpoint,
      userinfo_endpoint: RedmineOidcProvider::Config.userinfo_endpoint,
      jwks_uri: RedmineOidcProvider::Config.jwks_uri,
      response_types_supported: ['code'],
      subject_types_supported: ['public'],
      id_token_signing_alg_values_supported: ['RS256'],
      scopes_supported: RedmineOidcProvider::Config::SUPPORTED_SCOPES,
      token_endpoint_auth_methods_supported: %w[client_secret_basic client_secret_post],
      grant_types_supported: ['authorization_code'],
      claims_supported: %w[sub preferred_username name given_name family_name email email_verified],
      # Only advertise S256. `plain` PKCE offers no protection against an
      # interceptor and must never be advertised when S256 is available.
      code_challenge_methods_supported: %w[S256]
    }
  end
end
