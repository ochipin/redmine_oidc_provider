# frozen_string_literal: true

module RedmineOidcProvider
  # Makes Doorkeeper treat `nonce` as a custom access-token attribute, so the
  # OIDC nonce survives the whole round trip:
  #   authorize params -> PreAuthorization -> access grant -> access token
  #
  # Every hop reads Doorkeeper.config.custom_access_token_attributes at request
  # time (PreAuthorization#initialize slices it out of the params;
  # Authorization::Code merges it into the grant; AuthorizationCodeRequest slices
  # it from the grant onto the token). The authorize controller also auto-permits
  # these fields — pre_auth_param_fields == custom_access_token_attributes + [...]
  # — so `nonce` is NOT dropped by strong params on the way in.
  #
  # Prepended onto Doorkeeper::Config (a gem object Zeitwerk never reloads) and
  # composed with `super`, so whatever Redmine core configures is preserved and
  # `:nonce` is added on top (core configures nothing here today; this is
  # future-proof). Doorkeeper normalizes these names to symbols
  # (authorizations_controller#custom_access_token_attributes maps &:to_sym), so
  # we contribute a symbol.
  #
  # Note: this only has an effect once the `nonce` columns exist on both
  # oauth_access_grants and oauth_access_tokens (see db/migrate). Before the
  # migration runs, Doorkeeper simply has nowhere to store the value and the
  # id_token carries no nonce — a safe no-op.
  module ConfigExtension
    def custom_access_token_attributes
      Array(super) | [:nonce]
    end
  end
end
