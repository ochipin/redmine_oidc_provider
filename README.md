# Redmine OIDC Provider

**English** | [日本語](README.ja.md)

**A small plugin that turns Redmine into an OpenID Connect provider (IdP) on top of its built-in OAuth2 provider, so external apps like [Forgejo](https://forgejo.org/) can sign users in with their Redmine accounts.**

Redmine 6.1 already ships an OAuth2 provider (the bundled `doorkeeper` gem). This plugin adds the OpenID Connect layer on top of it — a discovery document, a JWKS endpoint, ID token issuance, and a userinfo endpoint — without pulling in any external OIDC gem. Only the `jwt` gem is used, and only to sign/format the ID token.

The plugin itself makes **no outbound network calls**: it is a pure identity provider that reads Redmine users and signs tokens locally. That means it **works as-is in air-gapped / on-premises networks.** The RSA signing key is never stored in the repository; it is injected via the environment.

## Features

**OIDC discovery** — serves `/.well-known/openid-configuration` so clients can auto-configure every endpoint from one URL.

**JWKS endpoint** — publishes the RSA public key (RS256) with a stable `kid`, so clients can verify ID token signatures.

**ID token issuance** — injects a signed `id_token` (RS256 JWT) into the standard `/oauth/token` response for any grant carrying the `openid` scope. The stock token endpoint keeps its route; only the response body is extended.

**UserInfo endpoint** — serves `/oauth/userinfo` (bearer-authenticated, with CORS preflight) returning claims that match the granted scopes.

**Scope selection in the admin UI** — registers `openid` / `profile` / `email` so they appear as selectable checkboxes on the OAuth "Applications" admin form, with readable labels (no `rails runner` needed).

**nonce support** — echoes the OIDC `nonce` from the authorize request back into the ID token (replay protection), using Doorkeeper's `custom_access_token_attributes`. Backward compatible: if the client sends no nonce, none is added.

**Stable subject identifier** — `sub` is always the Redmine numeric user id: an immutable primary key that survives login/email changes, so a linked account never breaks on profile edits.

## Endpoints

| Endpoint | Path | Served by |
|----------|------|-----------|
| Discovery | `/.well-known/openid-configuration` | this plugin |
| JWKS | `/oauth/discovery/keys` | this plugin |
| UserInfo | `/oauth/userinfo` | this plugin |
| Authorization | `/oauth/authorize` | Redmine core (Doorkeeper) |
| Token (+ `id_token`) | `/oauth/token` | Redmine core; `id_token` injected by this plugin |

## Tested environment

- Redmine 6.1 (Doorkeeper ~> 5.8.2, Rails 7.2)
- No external dependencies at runtime other than the `jwt` gem — fully offline / on-prem friendly
- The signing key is supplied via environment variables (see [Configuration](#configuration))

## Directory structure

```
redmine_oidc_provider/
├── PluginGemfile                     # jwt gem only
├── init.rb                           # scope registration + id_token injection + nonce attribute
├── config/
│   ├── routes.rb                     # discovery / JWKS / userinfo routes
│   └── locales/{en,ja}.yml           # scope checkbox labels
├── db/migrate/
│   └── 001_add_nonce_to_oauth_tables.rb   # adds `nonce` column (grants + tokens)
├── app/controllers/
│   ├── oidc_discovery_controller.rb
│   ├── oidc_keys_controller.rb
│   └── oidc_userinfo_controller.rb
└── lib/redmine_oidc_provider/
    ├── config.rb                     # issuer + claims_for
    ├── signing_key.rb                # RSA key, JWK, kid
    ├── id_token.rb                   # RS256 JWT
    ├── token_response_extension.rb   # id_token injection seam
    └── config_extension.rb           # nonce as custom_access_token_attribute
```

## Installation

### Step 1: Place the plugin

Put the `redmine_oidc_provider` directory under Redmine's `plugins/`:

```
<REDMINE_ROOT>/plugins/redmine_oidc_provider/
```

### Step 2: Install the gem

The plugin declares only `jwt` in its `PluginGemfile`:

```sh
bundle install
```

### Step 3: Provide a signing key and issuer

Generate an RSA key (2048-bit or larger) and keep it outside the repository:

```sh
openssl genrsa -out /etc/redmine/oidc_signing.pem 2048
```

Then set the environment (in your Puma/Passenger service, Docker Compose, etc.):

```sh
OIDC_SIGNING_KEY_FILE=/etc/redmine/oidc_signing.pem
OIDC_ISSUER=https://redmine.example.com          # required; see Configuration
```

### Step 4: Run the migration

Required for nonce support (adds a `nonce` column to the Doorkeeper tables):

```sh
bundle exec rake redmine:plugins:migrate NAME=redmine_oidc_provider RAILS_ENV=production
```

### Step 5: Restart Redmine

Restart the web server (Puma / Passenger). On boot you should see:

```
[redmine_oidc_provider] id_token injection enabled on Doorkeeper::OAuth::TokenResponse
[redmine_oidc_provider] nonce registered as custom_access_token_attribute
```

### Verify

```sh
curl https://redmine.example.com/.well-known/openid-configuration   # returns JSON
curl https://redmine.example.com/oauth/discovery/keys               # returns a key with a kid
```

## Configuration

The signing key and issuer are read from the environment (the key is never committed):

| Variable | Required | Description |
|----------|----------|-------------|
| `OIDC_SIGNING_KEY_FILE` | one of these | Path to a PEM file holding the RSA private key (used to sign, and published in JWKS) |
| `OIDC_SIGNING_KEY` | one of these | The RSA private key PEM string, inline |
| `OIDC_ISSUER` | **required** | Issuer URL advertised in discovery and the `iss` claim. Must match exactly how clients reach Redmine (useful behind a reverse proxy or subpath). Must be set explicitly in every environment (no host-header fallback), so the issuer is auditable and never differs silently between dev and production. No trailing slash. |
| `OIDC_ALLOWED_CLIENTS` | optional | Comma-separated list of client UIDs permitted to obtain an id_token (act as OIDC RPs). Unset ⇒ all OAuth2 clients may. Set this to separate "may use OAuth2" from "trusted as an OIDC login source" once you add privileged RPs (Grafana, Wazuh, RunDeck). |
| `OIDC_ID_TOKEN_TTL` | optional | id_token lifetime in seconds. Default `300`. An id_token is verified immediately by the RP, so keep it short; widen only for a specific RP that needs it. |
| `OIDC_EMAIL_VERIFIED_POLICY` | optional | `never` (default) or `always`. `never` omits the `email_verified` claim entirely. Only set `always` when your operational policy guarantees email integrity (LDAP sync / admin-approved changes); otherwise an RP that auto-links by verified email could be tricked into account takeover. |
| `OIDC_CORS_ORIGINS` | optional | Comma-separated exact origins allowed to read `/oauth/userinfo` from browser JS. **Empty by default (no CORS headers, no wildcard).** Server-to-server RPs (Forgejo, Grafana, Wazuh, RunDeck backends) do not need this. Add only browser-SPA RP origins; they are echoed back per-origin, never `*`. |
| `OIDC_FORCE_CONSENT` | optional | Controls the consent screen ("Authorize &lt;app&gt;?"). Unset/`false` (default) = **first-login-only**: the screen is shown the first time a user authorizes a client for some scopes, then skipped while a valid token still covers them. `true` = always ask (Doorkeeper's default). **Note: this is a Doorkeeper-wide setting and affects the consent screen for every OAuth2 client on this Redmine, not just OIDC RPs.** |

### Which of these do I actually need?

The table above is the full reference. In practice most deployments only set the
first two. Use this as a decision guide:

**Minimal setup (server-to-server RPs like Forgejo, Grafana, Wazuh, RunDeck).**
Set only these two; leave everything else at its default:

```
OIDC_SIGNING_KEY_FILE=/etc/redmine/oidc_signing.pem
OIDC_ISSUER=https://redmine.example.com
```

The remaining variables are opt-in. Add one only when its specific condition below applies:

- **`OIDC_ALLOWED_CLIENTS`** — set it once you have **two or more RPs** and want to
  restrict which of them may obtain an id_token. When you set it, list **every**
  RP's Client ID (the `uid` shown on the Applications admin page), including ones
  that already worked — any RP not listed is refused immediately.
  Example: `OIDC_ALLOWED_CLIENTS=<forgejo-uid>,<grafana-uid>`
  While you only have one RP, leave it unset (all clients allowed).

- **`OIDC_EMAIL_VERIFIED_POLICY`** — leave at the default `never` unless **both**
  are true: (1) an RP actually requires `email_verified`, and (2) email addresses
  in your Redmine cannot be spoofed (e.g. mail is LDAP-synced and not editable in
  Redmine, or changes require admin approval). Only then set `always`. If email
  correctness cannot be guaranteed, keep `never` — authentication still works via
  the stable `sub`, so omitting the claim is harmless.
  Example (only when both conditions hold): `OIDC_EMAIL_VERIFIED_POLICY=always`

- **`OIDC_CORS_ORIGINS`** — only needed when a **browser-based SPA RP** (JavaScript
  running in the user's browser) calls `/oauth/userinfo` directly. Server-side RPs
  never trigger CORS, so leave it empty for Forgejo/Grafana/Wazuh/RunDeck. If you
  do add a SPA, list its exact origin (scheme + host + port).
  Example: `OIDC_CORS_ORIGINS=https://spa.example.com`

- **`OIDC_ID_TOKEN_TTL`** — the default `300` (5 minutes) is fine for almost
  everyone. Only change it if a specific RP rejects tokens for being too short-lived.

- **`OIDC_FORCE_CONSENT`** — leave unset for the usual experience: the "Authorize
  &lt;app&gt;?" screen appears only on a user's **first** login to each client, then is
  skipped on subsequent logins. Set it to `true` only if you want the consent
  screen shown on **every** login. Remember this toggle is Doorkeeper-wide: it
  governs the consent screen for all OAuth2 clients on this Redmine.

## Registering a client

For each app that will sign in via Redmine (e.g. Forgejo):

1. In Redmine, go to **Administration → Applications → New application**.
2. Set a **Name** and the **Redirect URI**. The redirect URI must match the client's callback **exactly** (scheme, host, path, no trailing slash).
3. Under **Scopes**, check **Openid**, **Profile**, and **Email**.
4. Save, then note the generated **Client ID** and **Client Secret**.
5. On the client side, point its OIDC configuration at the discovery URL:
   `https://redmine.example.com/.well-known/openid-configuration`, and make sure the client requests the `profile` and `email` scopes (otherwise those claims are not issued).

## Scopes and claims

| Scope | Claims returned |
|-------|-----------------|
| `openid` | `sub` (Redmine numeric user id — immutable) |
| `profile` | `preferred_username` (login), `name`, `given_name`, `family_name` |
| `email` | `email`, `email_verified` |

## Security notes

- **Key management** — the RSA private key is only ever read from the environment; it is not part of the plugin or the repository.
- **Stable `sub`** — the subject is the immutable Redmine user id, so email/login changes never break an already-linked external account. Deleting and recreating a Redmine user produces a new id (a genuinely new identity).
- **No outbound calls** — the provider does not contact any external service, making it suitable for closed networks.
- **nonce** — replay protection is supported once the migration is applied.

## Uninstall

1. (Optional) Roll back the nonce migration:
   ```sh
   bundle exec rake redmine:plugins:migrate NAME=redmine_oidc_provider VERSION=0 RAILS_ENV=production
   ```
2. Remove `plugins/redmine_oidc_provider/`.
3. Restart Redmine.

Redmine's OAuth2 provider keeps working on its own; only the OIDC layer is removed.

## License

This plugin is released under the MIT License. See [LICENSE](LICENSE) for details.
