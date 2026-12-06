# OAuth authorization server

MainCourse is an OAuth 2.1 authorization server. A remote MCP client such as a
Claude custom connector uses it to get a token that acts for one MainCourse
user. Doorkeeper 5.9.10 issues the authorization codes, checks PKCE, and issues,
refreshes and revokes the tokens. The code under `AuthorizationServer::` adds the
four things Claude needs that Doorkeeper does not have: two metadata documents,
client registration, and a token that is bound to one resource.

This is not social sign-in. In `docs/oauth-sign-in.md` MainCourse is a client of
Apple and Google, and that code lives in `Oauth::`. Here MainCourse is the
server, and nothing is shared between the two.

The `/mcp` endpoint that accepts these tokens is not part of the authorization
server. `docs/mcp-server.md` describes it.

## Endpoints

| Endpoint | What it does | Code |
|---|---|---|
| `GET /.well-known/oauth-protected-resource` and the same path with `/mcp` appended | RFC 9728. Names the MCP resource and this authorization server. | `MetadataController#protected_resource` |
| `GET /.well-known/oauth-authorization-server` | RFC 8414. Lists the endpoints and what the server supports. | `MetadataController#authorization_server` |
| `POST /oauth/register` | RFC 7591. Registers a public client. | `RegistrationsController`, `ClientRegistration` |
| `GET /oauth/authorize` | Shows the consent screen. A signed-out user signs in first. | `AuthorizationsController`, `app/views/authorization_server/authorizations/` |
| `POST /oauth/authorize` | The **Allow** button. Redirects to the client with a code. | Doorkeeper |
| `DELETE /oauth/authorize` | The **Cancel** button. Redirects to the client with `access_denied`. | Doorkeeper |
| `POST /oauth/token` | Exchanges a code or a refresh token for a new pair of tokens. | `TokensController` |
| `POST /oauth/revoke` | RFC 7009. Revokes a token for the client that owns it. | Doorkeeper |

The controllers are in `app/controllers/authorization_server/`. The two with a
Doorkeeper parent add only what the sections below describe. Doorkeeper also
mounts `GET /oauth/authorize/native`, which displays a code for out-of-band
clients. Registration refuses out-of-band redirect URIs, so no flow leads there.
The admin, authorized-applications, token-info and introspection routes are not
mounted.

## How a client connects

1. The client reads the protected resource metadata and then the authorization
   server metadata.
2. The client registers itself and gets a `client_id`. Claude registers a new
   client for every connection.
3. The client sends the user's browser to `/oauth/authorize` with a PKCE
   challenge and `resource=https://app.getmaincourse.com/mcp`.
4. The user signs in if needed, with a password, Google or Apple, and returns to
   the same URL. `Authentication#request_authentication` keeps that URL in the
   session.
5. The user presses **Allow**. The browser goes back to the client with a code.
6. The client exchanges the code and its PKCE verifier for an access token that
   lasts one hour and a refresh token.

## Where each rule lives

**Identity.** `AuthorizationServer.issuer` and `AuthorizationServer.mcp_resource`
derive from `config.x.canonical_host`. Both metadata documents use them, so a
request on another accepted host still gets the canonical URLs.

**Doorkeeper configuration.** `config/initializers/doorkeeper.rb` allows only the
authorization code grant with refresh tokens, requires PKCE with S256, and
stores tokens and codes as SHA-256. Every client is public. No client has a
secret.

**Resource binding (RFC 8707).** `AuthorizationsController#bind_resource` runs
before the consent screen and before **Allow**. It writes the canonical resource
into `params`, and `custom_access_token_attributes [ :resource ]` makes
Doorkeeper copy that value to the code, to the token and to every refreshed
token. An absent `resource` means the MCP resource. Any other resource goes back
to the client's redirect URI as `invalid_target`.
`TokensController#check_resource` answers a foreign `resource` on a token
request with the same error code. `McpServer::TokenVerifier` compares
`token.resource` with `AuthorizationServer.mcp_resource` and refuses a token
without one.

**Scope.** The only scope is `recipes`. `bind_resource` also sets `scope` to it,
because some clients ask for `offline_access` or for nothing. Refresh tokens are
always issued.

**Refresh rotation.** The `previous_refresh_token` column selects Doorkeeper's
rotation mode. A refresh returns a new pair, and the old refresh token stays
valid until the new access token is first used. A client that lost the response
can therefore refresh again. `McpServer::TokenVerifier` calls
`revoke_previous_refresh_token!` on each token it accepts, so the old refresh
token dies when the new access token is first used. Refresh tokens have no
expiry of their own.

**Client registration.** `ClientRegistration` accepts 1 to 5 redirect URIs. Each
must be https, or http on a loopback host (Claude Code), with no fragment and no
user info. It replaces the auth method, grant types, response types and scope
that the client sends. It strips control and formatting characters from the
client name, because the consent screen shows that name. Registration is limited
to 20 per hour for one address and 300 per day in total.

**Consent screen.** It uses the `authentication` layout and the `web.oauth.*`
strings in English, German and Polish. It shows the redirect host, which a client
cannot fake, next to the name, which a client chooses. The response carries
`Content-Security-Policy: frame-ancestors 'none'`. Both forms set
`data-turbo="false"`, because Turbo would follow the redirect to the client with
`fetch` and fail. The language picker keeps the authorization parameters
(`ApplicationHelper#language_return_path`).

**CORS.** `config/initializers/cors.rb` opens `/oauth/token`, `/oauth/register`,
`/oauth/revoke`, `/.well-known/*` and `/mcp` to any origin for browser-based
clients. `/oauth/authorize` is not on that list.

**Cleanup.** `AuthorizationServer::PruneJob` runs daily from
`config/recurring.yml`. It ends connections whose newest token is 90 days old,
deletes revoked tokens and spent codes, and deletes clients older than a day
that have no live token and no pending code. Nothing else deletes a client.
**Disconnect** in Settings (`ConnectedApp.disconnect`) only revokes a client's
tokens and codes for that user.

**Data.** `oauth_applications`, `oauth_access_grants` and `oauth_access_tokens`
are Doorkeeper's tables plus a `resource` column on the last two. Deleting a
user deletes that user's codes and tokens. An OAuth access token is not an
`ApiToken`, and `/api/v1` refuses it.

## Doorkeeper internals to check on an upgrade

The gem is pinned in the `Gemfile`. `bind_resource` depends on three things that
are not public API:

- the private `pre_auth` method of `Doorkeeper::AuthorizationsController`
- that `pre_auth` reads `resource` and `scope` from `params`
- `Doorkeeper::OAuth::PreAuthorization#client_valid?`

The consent view also reads `@pre_auth`, as Doorkeeper's own views do. After an
upgrade, run `bin/rails test test/integration/oauth_*_test.rb`.
`oauth_resource_binding_test.rb` fails if any of the three changes.

## Test locally

In development the issuer is `http://localhost:3000`. To check the endpoints
there, start `bin/dev` and run:

```sh
curl http://localhost:3000/.well-known/oauth-protected-resource/mcp
curl http://localhost:3000/.well-known/oauth-authorization-server
curl -X POST http://localhost:3000/oauth/register \
	-H 'Content-Type: application/json' \
	-d '{"client_name":"Test","redirect_uris":["http://localhost:8080/callback"]}'
```

A client outside your machine needs a public https host:

1. Run `ngrok http 3000` and copy the host that ngrok prints, for example
   `abc123.ngrok.app`.
2. Start the app with that host: `NGROK_HOST=abc123.ngrok.app bin/dev`.
   `config/environments/development.rb` accepts the host and makes it the
   issuer.
3. Run `npx @modelcontextprotocol/inspector`. Choose the Streamable HTTP
   transport and enter `https://abc123.ngrok.app/mcp`.
4. When MainCourse asks you to sign in, use the seed user `test@example.com`
   with the password `password123`.

`docs/mcp-server.md` shows how to call the tools with the token, including from
the Inspector CLI without ngrok.

## Tests

| File | Covers |
|---|---|
| `test/integration/oauth_authorization_test.rb` | sign-in and return, the consent screen, PKCE, deny |
| `test/integration/oauth_resource_binding_test.rb` | `resource` and scope at authorize, token and refresh |
| `test/integration/oauth_metadata_test.rb` | both metadata documents |
| `test/integration/oauth_client_registration_test.rb` | registration rules and rate limits |
| `test/integration/oauth_cors_test.rb` | preflights |
| `test/integration/oauth_end_to_end_test.rb` | the whole flow from discovery to revocation |
| `test/jobs/authorization_server/prune_job_test.rb` | each cleanup rule |
