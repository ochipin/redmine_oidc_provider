# frozen_string_literal: true

# Adds a `nonce` column to Doorkeeper's access-grant and access-token tables so
# the OIDC `nonce` from the authorize request can round-trip into the id_token.
#
# Doorkeeper's custom_access_token_attributes [:nonce] (enabled in init.rb via
# RedmineOidcProvider::ConfigExtension) copies the value across every hop:
#   authorize params -> PreAuthorization -> access grant -> access token
# but ONLY if BOTH tables physically have the column. This migration adds them.
#
# Apply with:
#   bundle exec rake redmine:plugins:migrate NAME=redmine_oidc_provider RAILS_ENV=production
#
# Redmine 6.1 runs on Rails 7.2, hence Migration[7.2].
class AddNonceToOauthTables < ActiveRecord::Migration[7.2]
  def up
    unless column_exists?(:oauth_access_grants, :nonce)
      add_column :oauth_access_grants, :nonce, :string, null: true
    end
    unless column_exists?(:oauth_access_tokens, :nonce)
      add_column :oauth_access_tokens, :nonce, :string, null: true
    end
  end

  def down
    remove_column :oauth_access_grants, :nonce if column_exists?(:oauth_access_grants, :nonce)
    remove_column :oauth_access_tokens, :nonce if column_exists?(:oauth_access_tokens, :nonce)
  end
end
