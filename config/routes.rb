# frozen_string_literal: true

# Only the OIDC-specific endpoints are declared here. The token endpoint is NOT
# overridden via routing — Redmine's use_doorkeeper owns /oauth/token and plugin
# routes cannot win over it (confirmed: even routes.prepend lost, recognize_path
# still resolved to doorkeeper/tokens). Instead, id_token is injected by
# prepending a module onto Doorkeeper::OAuth::TokenResponse (a gem PORO that is
# never reloaded), so the stock TokensController keeps its route and simply
# renders our extended body. See init.rb and
# lib/redmine_oidc_provider/token_response_extension.rb.
RedmineApp::Application.routes.draw do
  # OIDC discovery + JWKS (public)
  get '/.well-known/openid-configuration', to: 'oidc_discovery#show'
  get '/oauth/discovery/keys',             to: 'oidc_keys#show'

  # Userinfo (bearer-authenticated) + CORS preflight
  get   '/oauth/userinfo', to: 'oidc_userinfo#show'
  match '/oauth/userinfo', to: 'oidc_userinfo#preflight', via: :options
end
