# frozen_string_literal: true

module RedmineOidcProvider
  # Shared helpers: issuer URL resolution, env-driven security policy, and the
  # mapping from a Redmine user to OIDC claims. Used by the discovery, userinfo,
  # and ID token code so the values stay consistent across all three.
  module Config
    module_function

    SUPPORTED_SCOPES = %w[openid profile email].freeze

    # ---- issuer ------------------------------------------------------------
    #
    # The issuer. MUST match exactly what the client (Forgejo etc.) expects, or
    # discovery validation fails with "unexpected issuer URI".
    #
    # `iss` is a root of trust for every RP: an id_token is only trusted if its
    # `iss` matches. We therefore never derive it from a mutable, admin-editable
    # Setting.host_name (that value can also be influenced by the Host header on
    # some setups) — issuer confusion risk. It must always be set explicitly via
    # OIDC_ISSUER, in every environment, so the issuer is auditable and never
    # differs silently between dev and production.
    #
    # No trailing slash (endpoints are appended with a leading slash).
    def issuer
      raw = ENV['OIDC_ISSUER'].presence
      raise 'redmine_oidc_provider: OIDC_ISSUER must be set' if raw.nil?

      raw.sub(%r{/+\z}, '')
    end

    def authorization_endpoint = "#{issuer}/oauth/authorize"
    def token_endpoint         = "#{issuer}/oauth/token"
    def userinfo_endpoint      = "#{issuer}/oauth/userinfo"
    def jwks_uri               = "#{issuer}/oauth/discovery/keys"

    # ---- security policy (env-driven) --------------------------------------

    # id_token lifetime in seconds. An id_token proves an authentication event
    # and is verified by the RP immediately, so it need not be long-lived.
    # Default 300s (strict); widen via env only if a specific RP needs it.
    def id_token_ttl
      (ENV['OIDC_ID_TOKEN_TTL'].presence || 300).to_i
    end

    # Allowlist of client uids permitted to obtain an id_token (i.e. act as OIDC
    # RPs). Empty/unset => allow all (back-compat). Set it to separate "may use
    # OAuth2" from "trusted as an OIDC login source" once you add privileged RPs
    # like Grafana/Wazuh.
    def allowed_clients
      ENV['OIDC_ALLOWED_CLIENTS'].to_s.split(',').map(&:strip).reject(&:blank?)
    end

    def client_allowed?(uid)
      list = allowed_clients
      list.empty? || list.include?(uid.to_s)
    end

    # email_verified policy. Redmine has no real email-verification concept, so
    # emitting `email_verified: true` unconditionally is unsafe: an RP that
    # auto-links local accounts by verified email could be tricked into account
    # takeover if someone can change a Redmine address.
    #
    #   "never"  (default) — do not emit email_verified at all
    #   "always"           — emit true; ONLY declare this when your operational
    #                        policy guarantees email integrity (LDAP sync,
    #                        admin-approved changes, etc.)
    def emit_email_verified?
      ENV['OIDC_EMAIL_VERIFIED_POLICY'].to_s == 'always'
    end

    # CORS: origins allowed to read userinfo from browser JS. Server-to-server
    # RPs (Forgejo/Grafana/Wazuh/RunDeck backends) never trigger CORS, so this
    # is empty by default — no wildcard. Add browser-SPA RP origins explicitly.
    def cors_origins
      ENV['OIDC_CORS_ORIGINS'].to_s.split(',').map(&:strip).reject(&:blank?)
    end

    # ---- claims ------------------------------------------------------------

    # Maps a Redmine user to OIDC claims. `scopes` limits which claims are
    # returned (profile => name/preferred_username, email => email).
    # `sub` is always user.id: an immutable primary key that survives login or
    # email changes and satisfies OIDC's "locally unique, never reassigned".
    def claims_for(user, scopes)
      scopes = Array(scopes).map(&:to_s)
      claims = { 'sub' => user.id.to_s }

      if scopes.include?('profile')
        claims['preferred_username'] = user.login
        claims['name']              = user.name
        claims['given_name']        = user.firstname
        claims['family_name']       = user.lastname
      end

      if scopes.include?('email')
        claims['email'] = user.mail
        # Only assert verification when policy explicitly allows it; otherwise
        # omit the claim entirely (emitting `false` makes some RPs treat the
        # account differently, which we don't want to imply either).
        claims['email_verified'] = true if emit_email_verified?
      end

      claims
    end
  end
end
