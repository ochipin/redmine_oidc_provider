# frozen_string_literal: true

require 'openssl'
require 'digest'

module RedmineOidcProvider
  # Loads and caches the RSA signing key used to sign ID tokens, and derives a
  # stable `kid` shared between the ID token header and the JWKS endpoint.
  #
  # Keys never live in the repository. They are injected via the environment,
  # ideally materialised from OpenBao to a file with strict perms:
  #
  #   ACTIVE (used to sign + published in JWKS):
  #     * OIDC_SIGNING_KEY        — PEM string directly, or
  #     * OIDC_SIGNING_KEY_FILE   — path to a PEM file outside the repo
  #
  #   RETIRING (verify-only; published in JWKS but NEVER used to sign):
  #     * OIDC_SIGNING_KEY_RETIRING       — PEM string, or
  #     * OIDC_SIGNING_KEY_RETIRING_FILE  — path to a PEM file
  #
  # Rotation without downtime: generate a new key, set it as ACTIVE, move the
  # old one to RETIRING. New id_tokens are signed by the new key; id_tokens
  # still in flight signed by the old key keep validating because the old public
  # key remains in JWKS. Once all old id_tokens have expired (<= id_token_ttl),
  # drop RETIRING.
  module SigningKey
    module_function

    class MissingKeyError < StandardError; end

    # ---- active key --------------------------------------------------------

    def private_key
      @private_key ||= load_key(active_pem)
    end

    def public_key
      @public_key ||= private_key.public_key
    end

    # Stable key id derived from the public key. Shared by the JWKS entry and
    # the ID token header so the RP can match them. Different modulus => new kid.
    def kid
      @kid ||= kid_for(public_key)
    end

    def available?
      active_pem.present?
    rescue StandardError
      false
    end

    # ---- JWKS (active + optional retiring) ---------------------------------

    # All public JWKs to publish: the active key first, then the retiring key if
    # configured (and if it is a distinct key). Verify-only keys let RPs validate
    # tokens signed just before a rotation.
    def public_jwks
      jwks = [jwk_for(public_key, kid)]

      rp = retiring_public_key
      if rp
        rkid = kid_for(rp)
        jwks << jwk_for(rp, rkid) unless rkid == kid
      end
      jwks
    end

    # ---- internal ----------------------------------------------------------

    def kid_for(pubkey)
      Digest::SHA256.hexdigest(pubkey.to_der)[0, 16]
    end

    def jwk_for(pubkey, key_id)
      JWT::JWK.new(pubkey).export.merge(
        'use' => 'sig',
        'alg' => 'RS256',
        'kid' => key_id
      )
    end

    def load_key(pem)
      raise MissingKeyError, 'No OIDC signing key configured' if pem.blank?

      OpenSSL::PKey::RSA.new(pem)
    end

    def active_pem
      read_pem('OIDC_SIGNING_KEY', 'OIDC_SIGNING_KEY_FILE')
    end

    def retiring_pem
      read_pem('OIDC_SIGNING_KEY_RETIRING', 'OIDC_SIGNING_KEY_RETIRING_FILE')
    end

    def retiring_public_key
      @retiring_public_key ||= begin
        pem = retiring_pem
        pem.present? ? OpenSSL::PKey::RSA.new(pem).public_key : nil
      rescue StandardError => e
        Rails.logger.error(
          "[redmine_oidc_provider] retiring key unreadable, ignoring: #{e.class}: #{e.message}"
        )
        nil
      end
    end

    def read_pem(inline_var, file_var)
      if ENV[inline_var].present?
        ENV[inline_var]
      elsif ENV[file_var].present?
        File.read(ENV[file_var])
      end
    end

    # For tests / key rotation: clear memoised values.
    def reset!
      @private_key = @public_key = @kid = @retiring_public_key = nil
    end
  end
end
