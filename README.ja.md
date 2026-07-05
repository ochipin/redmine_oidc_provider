# Redmine OIDC Provider

[English](README.md) | **日本語**

**Redmine 内蔵の OAuth2 プロバイダの上に OpenID Connect 層を追加し、Redmine を IdP（OpenID Connect プロバイダ）にする小さなプラグインです。[Forgejo](https://forgejo.org/) などの外部アプリを、Redmine アカウントでログインさせられます。**

Redmine 6.1 は OAuth2 プロバイダ機能（同梱の `doorkeeper` gem）を標準で持っています。このプラグインは、その上に OpenID Connect 層 — discovery ドキュメント・JWKS エンドポイント・ID トークン発行・userinfo エンドポイント — を追加します。外部の OIDC gem は一切使わず、`jwt` gem だけを ID トークンの署名／整形に用います。

プラグイン本体は**外部への通信を一切行いません**。Redmine のユーザを読み、トークンをローカルで署名するだけの純粋な IdP です。そのため、**閉域環境（オンプレ／社内ネットワーク）でもそのまま動作します。** RSA 署名鍵はリポジトリには置かず、環境変数から注入します。

## 機能

**OIDC discovery** — `/.well-known/openid-configuration` を返し、クライアントが 1 つの URL から全エンドポイントを自動設定できます。

**JWKS エンドポイント** — RSA 公開鍵（RS256）を安定した `kid` 付きで公開し、クライアントが ID トークンの署名を検証できます。

**ID トークン発行** — `openid` スコープを持つグラントに対し、標準の `/oauth/token` レスポンスへ署名済み `id_token`（RS256 JWT）を差し込みます。トークンエンドポイントのルートは本体のまま、レスポンス本文だけを拡張します。

**UserInfo エンドポイント** — `/oauth/userinfo`（Bearer 認証・CORS プリフライト対応）を返し、付与スコープに応じたクレームを提供します。

**管理画面でのスコープ選択** — `openid` / `profile` / `email` を登録し、OAuth「アプリケーション」管理画面のスコープ欄に、分かりやすいラベル付きのチェックボックスとして表示します（`rails runner` 不要）。

**nonce 対応** — authorize リクエストの OIDC `nonce` を ID トークンに echo し返します（リプレイ対策）。Doorkeeper の `custom_access_token_attributes` を利用。後方互換で、クライアントが nonce を送らなければ載せません。

**安定した subject 識別子** — `sub` は常に Redmine の数値ユーザ ID。ログイン名やメールの変更を跨いで不変の主キーなので、一度紐付いたアカウントがプロフィール編集で切れません。

## エンドポイント

| エンドポイント | パス | 提供元 |
|----------------|------|--------|
| Discovery | `/.well-known/openid-configuration` | 本プラグイン |
| JWKS | `/oauth/discovery/keys` | 本プラグイン |
| UserInfo | `/oauth/userinfo` | 本プラグイン |
| Authorization | `/oauth/authorize` | Redmine 本体（Doorkeeper） |
| Token（`id_token` 付き） | `/oauth/token` | Redmine 本体。`id_token` は本プラグインが差し込み |

## 動作確認環境

- Redmine 6.1（Doorkeeper ~> 5.8.2、Rails 7.2）
- 実行時の外部依存は `jwt` gem のみ — 完全オフライン／オンプレで動作
- 署名鍵は環境変数で供給（[設定](#設定)を参照）

## ディレクトリ構成

```
redmine_oidc_provider/
├── PluginGemfile                     # jwt gem のみ
├── init.rb                           # スコープ登録 + id_token 差し込み + nonce 属性
├── config/
│   ├── routes.rb                     # discovery / JWKS / userinfo のルート
│   └── locales/{en,ja}.yml           # スコープのチェックボックス用ラベル
├── db/migrate/
│   └── 001_add_nonce_to_oauth_tables.rb   # nonce 列を追加（grants + tokens）
├── app/controllers/
│   ├── oidc_discovery_controller.rb
│   ├── oidc_keys_controller.rb
│   └── oidc_userinfo_controller.rb
└── lib/redmine_oidc_provider/
    ├── config.rb                     # issuer + claims_for
    ├── signing_key.rb                # RSA 鍵・JWK・kid
    ├── id_token.rb                   # RS256 JWT
    ├── token_response_extension.rb   # id_token 差し込みの継ぎ目
    └── config_extension.rb           # nonce を custom_access_token_attribute 化
```

## インストール

### Step 1: プラグインを配置

`redmine_oidc_provider` ディレクトリを Redmine の `plugins/` 配下に置きます。

```
<REDMINE_ROOT>/plugins/redmine_oidc_provider/
```

### Step 2: gem をインストール

`PluginGemfile` には `jwt` だけを宣言しています。

```sh
bundle install
```

### Step 3: 署名鍵と issuer を用意

RSA 鍵（2048bit 以上）を生成し、リポジトリの外に置きます。

```sh
openssl genrsa -out /etc/redmine/oidc_signing.pem 2048
```

環境変数を設定します（Puma / Passenger のサービス定義や Docker Compose など）。

```sh
OIDC_SIGNING_KEY_FILE=/etc/redmine/oidc_signing.pem
OIDC_ISSUER=https://redmine.example.com          # 必須。「設定」を参照
```

### Step 4: マイグレーションを実行

nonce 対応に必須です（Doorkeeper のテーブルに `nonce` 列を追加）。

```sh
bundle exec rake redmine:plugins:migrate NAME=redmine_oidc_provider RAILS_ENV=production
```

### Step 5: Redmine を再起動

Web サーバ（Puma / Passenger）を再起動します。起動時に以下が出れば成功です。

```
[redmine_oidc_provider] id_token injection enabled on Doorkeeper::OAuth::TokenResponse
[redmine_oidc_provider] nonce registered as custom_access_token_attribute
```

### 動作確認

```sh
curl https://redmine.example.com/.well-known/openid-configuration   # JSON が返る
curl https://redmine.example.com/oauth/discovery/keys               # kid 付きの鍵が返る
```

## 設定

署名鍵と issuer は環境変数から読み込みます（鍵はコミットしません）。

| 変数 | 必須 | 説明 |
|------|------|------|
| `OIDC_SIGNING_KEY_FILE` | どちらか一方 | 署名に使う RSA 秘密鍵の PEM ファイルへのパス（署名に使用し、公開鍵を JWKS で公開） |
| `OIDC_SIGNING_KEY` | どちらか一方 | RSA 秘密鍵の PEM 文字列（直接指定） |
| `OIDC_ISSUER` | **必須** | discovery と `iss` クレームに出す issuer URL。**クライアントが Redmine へ到達する URL と完全一致**させること（リバースプロキシやサブパス配下で有用）。全環境で明示的な設定が必須（Host ヘッダへのフォールバックなし）。これにより issuer が監査可能になり、dev と本番で暗黙に食い違うことがない。末尾スラッシュなし。 |
| `OIDC_ALLOWED_CLIENTS` | 任意 | id_token の発行を許可するクライアント UID のカンマ区切りリスト（＝ OIDC RP として信頼する相手）。未設定なら全 OAuth2 クライアントに発行。Grafana・Wazuh・RunDeck のような特権 RP を足すときに「OAuth2 は許可するが OIDC ログインソースとしては信頼する」を分離するために設定する。 |
| `OIDC_ID_TOKEN_TTL` | 任意 | id_token の有効期限（秒）。既定 `300`。id_token は RP が受領後すぐ検証するので短く保つ。特定 RP が必要とする場合のみ延ばす。 |
| `OIDC_EMAIL_VERIFIED_POLICY` | 任意 | `never`（既定）または `always`。`never` は `email_verified` クレームを一切出さない。メール整合が担保されている場合（LDAP 同期・管理者承認による変更など）のみ `always` を指定する。さもないと、メールで自動リンクする RP がアカウント乗っ取りに悪用されうる。 |
| `OIDC_CORS_ORIGINS` | 任意 | `/oauth/userinfo` をブラウザ JS から読むことを許可するオリジンのカンマ区切りリスト。**既定は空（CORS ヘッダなし・ワイルドカードなし）**。サーバ間連携の RP（Forgejo・Grafana・Wazuh・RunDeck のバックエンド）には不要。ブラウザ SPA 型 RP のオリジンのみ追加する。許可時もオリジンごとにエコーバックし、`*` は使わない。 |
| `OIDC_FORCE_CONSENT` | 任意 | 承認画面（「&lt;アプリ&gt; を承認しますか？」）の挙動を制御する。未設定/`false`（既定）= **初回のみ**: ユーザーが各クライアントを初めて承認するときだけ画面を表示し、以降は有効なトークンが同じ scope をカバーしている限りスキップする。`true` = 毎回表示（Doorkeeper の既定）。**注意: これは Doorkeeper 全体の設定で、OIDC の RP に限らず、この Redmine 上の全 OAuth2 クライアントの承認画面に影響する。** |

### 結局どれを設定すればいい？

上の表が完全なリファレンスですが、実際の運用ではほとんどの環境で最初の2つだけ設定すれば十分です。以下を判断ガイドとして使ってください。

**最小構成（Forgejo・Grafana・Wazuh・RunDeck などサーバ間連携の RP）。**
次の2つだけ設定し、残りはすべて既定のままにする:

```
OIDC_SIGNING_KEY_FILE=/etc/redmine/oidc_signing.pem
OIDC_ISSUER=https://redmine.example.com
```

残りの変数はオプトイン。以下の条件に当てはまるときだけ追加する:

- **`OIDC_ALLOWED_CLIENTS`** — **RP が2つ以上**になり、そのうち id_token を発行してよい相手を制限したくなったら設定する。設定するときは、既に動いている RP も含めて**すべての** RP の Client ID（アプリケーション管理画面に表示される `uid`）を列挙すること。リストに書かれていない RP はその瞬間から拒否される。
  例: `OIDC_ALLOWED_CLIENTS=<forgejo の uid>,<grafana の uid>`
  RP が1つだけのうちは未設定のまま（全クライアント許可）。

- **`OIDC_EMAIL_VERIFIED_POLICY`** — 原則は既定の `never` のまま。次の**両方**が成り立つときだけ `always` にする: (1) RP が実際に `email_verified` を必要としている、かつ (2) Redmine 上のメールアドレスが詐称され得ない（例: メールは LDAP 同期で Redmine 上では変更不可、または変更に管理者承認が要る）。メールの正しさを保証できないなら `never` のまま。認証は不変の `sub` で成立するので、このクレームを出さなくても実害はない。
  例（両方の条件を満たすときのみ）: `OIDC_EMAIL_VERIFIED_POLICY=always`

- **`OIDC_CORS_ORIGINS`** — **ブラウザ上で動く SPA 型 RP**（ユーザーのブラウザ内の JavaScript）が `/oauth/userinfo` を直接叩く場合にのみ必要。サーバ側の RP は CORS を発生させないので、Forgejo・Grafana・Wazuh・RunDeck では空のままでよい。SPA を足す場合は、そのオリジン（スキーム + ホスト + ポート）を列挙する。
  例: `OIDC_CORS_ORIGINS=https://spa.example.com`

- **`OIDC_ID_TOKEN_TTL`** — 既定の `300`（5分）でほぼ問題ない。特定の RP が「有効期限が短すぎる」と拒否する場合にのみ変更する。

- **`OIDC_FORCE_CONSENT`** — 通常はそのまま（未設定）でよい。この場合「&lt;アプリ&gt; を承認しますか？」画面は、各クライアントへの**初回**ログイン時だけ表示され、以降のログインではスキップされる。**毎回**承認画面を出したい場合のみ `true` にする。このトグルは Doorkeeper 全体に効く点に注意（この Redmine 上の全 OAuth2 クライアントの承認画面を制御する）。

## クライアントの登録

Redmine 経由でログインさせる各アプリ（例：Forgejo）ごとに:

1. Redmine の **管理 → アプリケーション → 新しいアプリケーション**。
2. **名前**と**リダイレクト URI** を設定。リダイレクト URI はクライアントの callback と**完全一致**必須（スキーム・ホスト・パス、末尾スラッシュなし）。
3. **Scopes** で **Openid** / **Profile** / **Email** にチェック。
4. 保存後、生成された **アプリケーション ID（Client ID）** と **シークレット（Client Secret）** を控える。
5. クライアント側の OIDC 設定を discovery URL に向ける:
   `https://redmine.example.com/.well-known/openid-configuration`。あわせて、クライアントが `profile` / `email` スコープを**要求する**設定にすること（要求しないとそのクレームは発行されません）。

## スコープとクレーム

| スコープ | 返されるクレーム |
|----------|------------------|
| `openid` | `sub`（Redmine の数値ユーザ ID・不変） |
| `profile` | `preferred_username`（login）、`name`、`given_name`、`family_name` |
| `email` | `email`、`email_verified` |

## セキュリティ上の注意

- **鍵管理** — RSA 秘密鍵は環境変数からのみ読み込み、プラグインやリポジトリには含めません。
- **不変の `sub`** — subject は不変の Redmine ユーザ ID なので、メール／ログイン名の変更で外部アカウントの紐付けが切れません。ユーザを削除して作り直すと新しい ID（＝別人）になります。
- **外部通信なし** — IdP として外部サービスへ一切通信しないため、閉域環境に適します。
- **nonce** — マイグレーション適用後、リプレイ対策が有効になります。

## アンインストール

1. （任意）nonce マイグレーションをロールバック:
   ```sh
   bundle exec rake redmine:plugins:migrate NAME=redmine_oidc_provider VERSION=0 RAILS_ENV=production
   ```
2. `plugins/redmine_oidc_provider/` を削除。
3. Redmine を再起動。

Redmine の OAuth2 プロバイダはそのまま動き続けます。OIDC 層だけが外れます。

## ライセンス

このプラグインは MIT ライセンスの下で公開されています。詳細は [LICENSE](LICENSE) を参照してください。
