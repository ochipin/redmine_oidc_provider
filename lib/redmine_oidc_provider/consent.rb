# frozen_string_literal: true

require 'set'

module RedmineOidcProvider
  # Controls the OAuth2 authorization ("consent") screen — the yellow
  # "Authorize <app>?" page Doorkeeper shows on /oauth/authorize.
  #
  # Default behaviour here is "consent on first login only": the first time a
  # user authorizes a given client we show the screen; on later logins, if a
  # still-valid access token for that client already covers the requested scopes,
  # we skip it. Set OIDC_FORCE_CONSENT=true to always show the screen.
  #
  # WHY WE NEED THIS instead of Doorkeeper's built-in skip:
  #   Doorkeeper already skips consent when a matching prior token exists, via
  #   `can_authorize_response?`. But that path is gated on
  #   `custom_access_token_attributes.empty?` — and this plugin registers `nonce`
  #   as a custom attribute for OIDC. So the built-in skip is permanently
  #   disabled for us, and the ONLY remaining lever is the `skip_authorization`
  #   config block, which is what this module backs.
  #
  # HOW DOORKEEPER 5.8.2 CALLS IT (verified against the gem source):
  #   Doorkeeper::Helpers::Controller#skip_authorization? runs
  #     instance_exec([current_resource_owner, pre_auth.client], &config.skip_authorization)
  #   i.e. the block receives ONE argument: a two-element array
  #   [resource_owner, client]. There is no pre_auth/scopes object here (the
  #   pre_auth hasn't matched custom attributes yet), so we match on the client
  #   and the user's existing tokens for that client.
  #
  # NOTE: `skip_authorization` is a Doorkeeper-wide setting, so this governs the
  # consent screen for every OAuth2 client on this Redmine, not only OIDC RPs.
  # That is intentional and documented in the README.
  module Consent
    module_function

    # OIDC_FORCE_CONSENT=true -> always show the consent screen.
    def force_consent?
      ENV['OIDC_FORCE_CONSENT'].to_s.strip.downcase == 'true'
    end

    # Returns the proc Doorkeeper's `skip_authorization` expects. Doorkeeper
    # calls it as instance_exec([resource_owner, client], &proc) inside the
    # controller, so the proc takes the pair and returns true to skip consent.
    def skip_proc
      proc do |pair|
        resource_owner, client = Array(pair)
        RedmineOidcProvider::Consent.skip?(client, resource_owner)
      end
    end

    # Decide whether the consent screen may be skipped. Skip only if the user
    # already holds a non-revoked, non-expired access token for this client
    # (i.e. they have consented at least once before) — unless force-consent is
    # on, in which case never skip.
    def skip?(client, resource_owner)
      return false if force_consent?
      return false unless client && resource_owner

      application = client.respond_to?(:application) ? client.application : client
      app_id = application.respond_to?(:id) ? application.id : nil
      owner_id = resource_owner.respond_to?(:id) ? resource_owner.id : nil
      return false unless app_id && owner_id

      token = Doorkeeper::AccessToken
              .where(application_id: app_id, resource_owner_id: owner_id, revoked_at: nil)
              .order(created_at: :desc)
              .detect { |t| t.respond_to?(:expired?) ? !t.expired? : true }

      !token.nil?
    rescue StandardError => e
      # Never let a consent-check error break the authorize flow; fall back to
      # showing the consent screen (the safe, default behaviour).
      Rails.logger.error("[redmine_oidc_provider] consent skip check failed, showing consent: #{e.class}: #{e.message}")
      false
    end
  end
end
