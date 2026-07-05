# frozen_string_literal: true

require 'redmine'

require File.expand_path('lib/redmine_oidc_provider/config', __dir__)
require File.expand_path('lib/redmine_oidc_provider/signing_key', __dir__)

# IMPORTANT — how this file is executed:
#
# Redmine does NOT `load` plugin init.rb at boot directly. Redmine::PluginLoader
# registers ONE `config.to_prepare` block and runs every plugin's init.rb from
# inside it (redmine 6.1.3, lib/redmine/plugin_loader.rb):
#
#     Rails.application.config.to_prepare do
#       PluginLoader.directories.each(&:run_initializer)   # <- our init.rb runs here
#     end
#
# So THIS FILE ALREADY EXECUTES INSIDE A to_prepare PASS. That single fact
# dictates everything below.

# --- OIDC scopes ------------------------------------------------------------
#
# Core builds Doorkeeper's optional scopes from Redmine::AccessControl:
#   optional_scopes(*(Redmine::AccessControl.permissions.map(&:name) << :admin))
# inside its own to_prepare (30-redmine.rb), which runs AFTER ours in the same
# pass. Registering the scopes in AccessControl HERE feeds that generation, so
# `openid`/`profile`/`email` end up in the configured scope list and survive
# core re-running its configure. (Pushing onto optional_scopes from a hook lost,
# because core replaces the whole list.) No project_module => not shown as
# project-level permissions; they only feed the OAuth2 scope list.
Redmine::AccessControl.map do |map|
  map.permission :openid,  {}, require: :loggedin
  map.permission :profile, {}, require: :loggedin
  map.permission :email,   {}, require: :loggedin
end

# --- id_token injection -----------------------------------------------------
#
# THE BUG THAT WAS HERE BEFORE:
#   The old init.rb wrapped the prepend in `Rails.application.config.to_prepare`.
#   But init.rb already runs *inside* Redmine's to_prepare pass (above). Adding a
#   to_prepare while prepare callbacks are executing appends to
#   `config.to_prepare_blocks` — an array Rails already copied into the reloader
#   during the :add_to_prepare_blocks finisher initializer. The late block is
#   therefore never wired to the executor and NEVER RUNS: not this pass, not on
#   reload. That's why no log ever appeared and included_modules stayed empty,
#   while AccessControl.map (a direct call, like this one) worked fine.
#
# THE FIX:
#   Prepend directly, right here, exactly like AccessControl.map. This runs on
#   every prepare pass (each reload in development, once in production). The
#   target — Doorkeeper::OAuth::TokenResponse — is a gem lib PORO loaded once and
#   never reloaded, so a single prepend persists. The `include?` guard keeps it
#   idempotent across dev reloads.
#
# Wrapped so a plugin-side problem (e.g. the jwt gem not installed yet) logs a
# clear line instead of taking down the whole Redmine boot.
begin
  require File.expand_path('lib/redmine_oidc_provider/token_response_extension', __dir__)

  unless Doorkeeper::OAuth::TokenResponse.include?(RedmineOidcProvider::TokenResponseExtension)
    Doorkeeper::OAuth::TokenResponse.prepend(RedmineOidcProvider::TokenResponseExtension)
    Rails.logger.info('[redmine_oidc_provider] id_token injection enabled on Doorkeeper::OAuth::TokenResponse')
  end
rescue LoadError => e
  Rails.logger.error("[redmine_oidc_provider] jwt gem unavailable; id_token disabled: #{e.message}")
rescue StandardError => e
  Rails.logger.error("[redmine_oidc_provider] failed to enable id_token injection: #{e.class}: #{e.message}")
end

# --- nonce round-trip (OIDC) ------------------------------------------------
#
# When an RP (Forgejo) sends `nonce` on the authorize request, the OP MUST echo
# it back in the id_token and the RP verifies it (replay protection). We make
# Doorkeeper carry `nonce` as a custom access-token attribute so the value rides
#   authorize params -> PreAuthorization -> access grant -> access token,
# then token_response_extension reads token.nonce and IdToken echoes it.
#
# Same seam style as above: prepend directly (init.rb runs inside a prepare
# pass), target a gem PORO (Doorkeeper::Config) that never reloads, compose with
# super, guard for idempotency. Needs the `nonce` columns from db/migrate; until
# that migration runs this is a harmless no-op (nowhere to store the value).
begin
  require File.expand_path('lib/redmine_oidc_provider/config_extension', __dir__)

  unless Doorkeeper::Config.include?(RedmineOidcProvider::ConfigExtension)
    Doorkeeper::Config.prepend(RedmineOidcProvider::ConfigExtension)
    Rails.logger.info('[redmine_oidc_provider] nonce registered as custom_access_token_attribute')
  end
rescue StandardError => e
  Rails.logger.error("[redmine_oidc_provider] failed to register nonce attribute: #{e.class}: #{e.message}")
end

Redmine::Plugin.register :redmine_oidc_provider do
  name 'Redmine OIDC Provider'
  author 'Suguru Ochiai'
  description 'Turns Redmine into an OpenID Connect provider (IdP) on top of ' \
              'the built-in OAuth2 provider, so external apps like Forgejo ' \
              'can authenticate users with their Redmine accounts. No external ' \
              'OIDC gem; only jwt is used.'
  version '0.1.0'
  requires_redmine version_or_higher: '6.1.0'
end
