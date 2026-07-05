# frozen_string_literal: true

require File.expand_path('consent', __dir__)

module RedmineOidcProvider
  # Prepended onto Doorkeeper::Config so that #skip_authorization always returns
  # our consent proc, regardless of how many times Doorkeeper rebuilds its
  # configuration (`Doorkeeper.configure` replaces the whole Config object, which
  # is why setting @skip_authorization on a single instance did not stick).
  #
  # Doorkeeper::Helpers::Controller#skip_authorization? calls:
  #   instance_exec([current_resource_owner, pre_auth.client], &config.skip_authorization)
  # so the proc we return receives one argument: [resource_owner, client].
  #
  # We deliberately ignore super (Doorkeeper's stored/default block). The default
  # is a no-op that never skips; core Redmine does not set a custom one. If that
  # assumption ever changes, force-consent (OIDC_FORCE_CONSENT=true) still lets an
  # operator fall back to always-ask behaviour.
  module ConsentExtension
    def skip_authorization(*)
      RedmineOidcProvider::Consent.skip_proc
    end
  end
end
