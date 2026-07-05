# frozen_string_literal: true

module RedmineOidcProvider
  # Adds `id_token` to the /oauth/token JSON response when the grant carries the
  # `openid` scope. Prepended onto Doorkeeper::OAuth::TokenResponse (see init.rb).
  #
  # Why THIS object, and not the route or the controller:
  #
  #   * The route (/oauth/token) is owned by Redmine's `use_doorkeeper`. A plugin
  #     route cannot win over it (confirmed earlier: even routes.prepend lost).
  #   * Doorkeeper::TokensController lives in the doorkeeper engine's
  #     app/controllers and is Zeitwerk-managed. Prepending onto it from a plugin
  #     is timing-sensitive, and the previous attempt failed for a *different*
  #     reason anyway (the prepend was wrapped in a nested `config.to_prepare`
  #     that never ran — see init.rb).
  #   * TokenResponse is a plain PORO in the doorkeeper gem's lib/. It is required
  #     once when the gem loads and Zeitwerk never reloads it, so a single prepend
  #     is permanent. And the stock TokensController#create simply renders
  #     `authorize_response.body` — which, after this prepend, is our merged body.
  #     Confirmed against Redmine 6.1.3 (doorkeeper ~> 5.8.2):
  #       - Doorkeeper::OAuth::BaseRequest#authorize builds TokenResponse.new(access_token)
  #         for every successful grant (authorization_code included).
  #       - TokenResponse exposes `attr_reader :token` (the Doorkeeper::AccessToken),
  #         which is all IdToken.build_for needs.
  #
  # This is essentially the same seam doorkeeper-openid_connect hooks into; we
  # just build/sign the RS256 JWT ourselves with the jwt gem.
  module TokenResponseExtension
    def body
      base = super

      id_token =
        begin
          RedmineOidcProvider::IdToken.build_for(token, nonce: oidc_nonce)
        rescue StandardError => e
          # A signing/build failure must never turn a valid OAuth2 token
          # response into a 500. Log and degrade to a plain (id_token-less)
          # response; pure-OAuth clients still work, and an OIDC client gets a
          # clean "missing id_token" rather than an opaque server error.
          Rails.logger.error(
            "[redmine_oidc_provider] id_token build failed: #{e.class}: #{e.message}"
          )
          nil
        end

      id_token ? base.merge('id_token' => id_token) : base
    end

    private

    # The OIDC nonce, echoed into the id_token when the RP sent one.
    #
    # With `nonce` registered as a custom_access_token_attribute (see
    # config_extension.rb) and the columns present (see db/migrate), Doorkeeper
    # copies the value authorize params -> grant -> token, so it is readable
    # straight off the access token here — no extra lookup needed.
    #
    # `token` is the Doorkeeper::AccessToken. If the migration has not been run
    # yet, it won't respond to :nonce and we return nil (the id_token then carries
    # no nonce, exactly as before — a safe no-op). `.presence` guards the case
    # where the RP sent no nonce (column present but empty).
    def oidc_nonce
      token.respond_to?(:nonce) ? token.nonce.presence : nil
    end
  end
end
