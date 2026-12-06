# MCP server

MainCourse serves a remote MCP server at `https://app.getmaincourse.com/mcp`. A
Claude user adds that URL as a custom connector, signs in to MainCourse, and
presses **Allow**. Claude can then save the recipe the user just talked about,
import a recipe from a link, search and read the user's recipes, change a
recipe, and put a recipe's ingredients on a shopping list.

The tokens come from the OAuth authorization server in
`docs/oauth-authorization-server.md`. This document covers what happens once a
client holds a token.

## Endpoints

| Request | Answer | Code |
|---|---|---|
| `POST /mcp` without a valid token | 401 with a `WWW-Authenticate` challenge that names the protected resource metadata | the gem's transport, `McpServer::TokenVerifier` |
| `POST /mcp` with a valid token | the JSON-RPC response, as `application/json` | `McpController`, `McpServer` |
| `GET /mcp` with a valid token | 405, because the server opens no event stream | the gem's transport |
| `DELETE /mcp` with a valid token | 200, because there is no session to end | the gem's transport |
| `GET /.well-known/oauth-protected-resource/mcp` | RFC 9728 metadata built by `McpServer.resource_metadata` | `AuthorizationServer::MetadataController` |

The challenge for a request without a token is exactly:

```
Bearer scope="recipes", resource_metadata="https://app.getmaincourse.com/.well-known/oauth-protected-resource/mcp"
```

A rejected token gets `error="invalid_token"` and an `error_description` in
front of the same parameters.

## How a request is served

The official `mcp` gem, pinned at 1.12.0 in the `Gemfile`, does the protocol
work. `McpController#handle` passes the request to
`McpServer.transport.handle_request` and copies the status, the headers and the
body into the response. It adds nothing else.

`McpServer.transport` builds a new `MCP::Server` and a new
`StreamableHTTPTransport` for every request. The transport is stateless and
answers in JSON, so no session lives in a Puma worker and no server-sent event
stream stays open. `dns_rebinding_protection` is off, because `config.hosts`
already refuses foreign `Host` headers and the endpoint takes no cookie.

The transport authenticates the request before it reads the body:

1. It reads the bearer token from the `Authorization` header.
2. `McpServer::TokenVerifier#verify` looks the token up with
   `Doorkeeper::AccessToken.by_token`. It refuses the token if the token is
   revoked or expired, if `resource` is not `AuthorizationServer.mcp_resource`
   (a token without a `resource` fails too), or if the user no longer exists.
3. The verifier calls `revoke_previous_refresh_token!`. The refresh token that
   the current token replaced stops working on this first use. See refresh
   rotation in `docs/oauth-authorization-server.md`.
4. The transport checks that the token has the `recipes` scope.

An `ApiToken` from the mobile apps is not a Doorkeeper token, so `/mcp` refuses
it. `/api/v1` refuses a Doorkeeper token in the same way.

Then the gem validates the tool arguments against the tool's `input_schema` and
calls `McpServer::Tool.call`. That method:

- builds an `McpServer::Caller` from the user id in the verified token,
- records activity with `User#touch_last_active!`,
- runs the tool under the user's `communication_locale`, so cookbook names and
  validation messages match the app,
- turns a `Refusal` and the other known errors into an error result.

`McpServer::Caller` is the only way a tool reaches data. `cookbook!(name)`
finds a cookbook among the user's cookbooks, `recipes` lists the recipes in
them, and `recipe!(id)` finds one recipe or refuses with `recipe_not_found`. A
recipe in someone else's cookbook is therefore not found, even when its id is
right.

## Tools

| Tool | What it does | Read only | Code |
|---|---|---|---|
| `save_recipe` | Saves a recipe from a name, ingredient lines and steps, with an optional cover image URL. | no | `tools/save_recipe.rb` |
| `import_recipe_from_url` | Starts a background import of a web page or video link. | no | `tools/import_recipe_from_url.rb` |
| `search_recipes` | Searches names, steps and ingredient lines, ignoring case and accents. | yes | `tools/search_recipes.rb` |
| `get_recipe` | Returns one recipe, or the state of an import that is running or failed. | yes | `tools/get_recipe.rb` |
| `update_recipe` | Changes the given fields, moves the recipe to another cookbook, or replaces the cover. | no | `tools/update_recipe.rb` |
| `add_to_shopping_list` | Adds a recipe's ingredients and free-form items to a shopping list. | no | `tools/add_to_shopping_list.rb` |

The files are in `app/services/mcp_server/`. Each tool answers twice: a text
for the model, and `structuredContent` with the same facts as JSON. A recipe in
`structuredContent` always carries `id`, `name`, `cookbook` and `url`. Tool
replies are in English. The descriptions say what a tool does and never tell
the model what to do.

`save_recipe` and `import_recipe_from_url` count toward the free plan's 15
recipes a month, under `ImportLimitable#within_import_limit`. `update_recipe`
and `add_to_shopping_list` do not.

## Add a tool

1. Create `app/services/mcp_server/tools/<name>.rb` with a subclass of
   `McpServer::Tool`. Set `tool_name`, `title`, `description`, `annotations`
   and `input_schema`.
2. In `annotations`, set `read_only_hint` and `destructive_hint`. The class does
   not load without both, because the gem would otherwise default to the least
   safe value.
3. Write `call` with keyword arguments that match the schema. Reach data only
   through `caller`. Return `ok(text, **structured)`, or raise
   `Refusal.new(:code, "sentence")`.
4. Add the class to `McpServer::TOOLS`.
5. Test the tool through `tools/call` over HTTP with `call_tool` from
   `test/test_helpers/mcp_test_helper.rb`.

`test/services/mcp_server/tool_contract_test.rb` fails when a class in
`McpServer::Tools` is missing from `McpServer::TOOLS`, or when a tool has no
title or description.

## Errors

A tool error is a normal JSON-RPC result with `isError: true`. Its text is one
sentence that the user can act on. `structuredContent.error` repeats the text
as `message` and adds a `code` plus the facts the model needs to recover:

```json
{ "code": "unknown_cookbook", "message": "No cookbook named \"Famly\". Cookbooks: My Recipes, Our Kitchen.",
  "cookbooks": ["My Recipes", "Our Kitchen"] }
```

The codes are a closed list in `McpServer::Tool::REFUSALS`. A `Refusal` with
any other code raises when it is built.

| Code | When | Extra fields |
|---|---|---|
| `import_limit_reached` | A free user's monthly recipes are used up. The text names the reset date and the Pro page. | `limit`, `resets_on` |
| `unknown_cookbook` | No cookbook, or more than one, has the given name. Also when `add_to_shopping_list` gets a cookbook that is not the recipe's. | `cookbooks` |
| `recipe_not_found` | The id is not a recipe in the caller's cookbooks. | |
| `recipe_still_importing` | `update_recipe` or `add_to_shopping_list` got a recipe whose import is running. | |
| `invalid_url` | `import_recipe_from_url` got a link that `RecipeImporters::UrlValidator` refuses. | |
| `nothing_to_change` | `update_recipe` got no field to change. | |
| `nothing_to_add` | `add_to_shopping_list` had nothing left to add. | `ingredients` |
| `validation_failed` | A model validation failed. | `errors` |
| `internal_error` | Anything unexpected. `Rails.error.report` records it. | |

Two kinds of error never reach a tool. The transport answers a bad or missing
token with HTTP 401. The gem answers arguments that break the schema with an
`isError` result whose text starts with `Invalid arguments:` or
`Missing required arguments:`.
`config/initializers/mcp.rb` sends the gem's own exceptions to `Rails.error`
without the request body, because the body holds the user's recipes.

## Retry safety

Claude can repeat a call when a response is lost. Each write converges on the
same result:

- `save_recipe` returns the first recipe with `created: false` when the same
  user saved the same name, steps and ingredient lines to the same cookbook in
  the last 10 minutes. The match runs under the user's row lock, uses no
  monthly slot, and works at the limit. The cover image is downloaded after the
  lock is released, and only while the recipe has no cover. A retry after a
  crash between the save and the download therefore attaches the image.
- `import_recipe_from_url` returns the placeholder of a pending import of the
  same link in the same cookbook. A finished or failed import does not match,
  so a later call starts a new import.
- `add_to_shopping_list` derives each item's `client_id` from the ingredient id,
  or from the list and the folded name of a free-form item.
  `ShoppingList::UpsertItems` updates the existing row and unchecks it instead
  of adding a second one.
- `update_recipe` sets fields to the given values, so a repeat changes nothing
  more.

Right after `save_recipe`, `ParseRecipeIngredientsJob` has not read the new
ingredient lines yet. Until it has, `add_to_shopping_list` matches `exclude`
against whole words of the raw line, cannot tell a staple, and cannot scale.
The reply names the lines it could not scale in `not_scaled`.

## Connected apps

Settings has a **Connected apps** section (`app/views/settings/_connected_apps.html.erb`).
It shows the `/mcp` URL with a copy button and the steps to add the connector
in Claude. Below that, each app the user authorized and did not disconnect has
a row. `ConnectedApp.for(user)` builds the rows from the user's tokens that are
not revoked. Last active is the newest token's `created_at`, which is within an
hour of the last call, because an access token lives an hour.

**Disconnect** calls `ConnectedApp.disconnect`, which revokes every token and
code that the app holds for the user. The next `/mcp` call gets 401, and the
refresh token gets `invalid_grant`. An id the user never connected matches no
token, so a user cannot disconnect someone else's app. `PruneJob` deletes the
client a day later.

## Test locally

Use the MCP Inspector CLI against a local server. It cannot sign in by itself,
so get a token through the real OAuth flow first:

1. Start a server: `bin/rails server -p 3000`. The issuer is
   `http://localhost:3000`.
2. Get a token as the seed user `test@example.com` with the password
   `password123`. Follow "How a client connects" in
   `docs/oauth-authorization-server.md` with curl, or with a small script that
   keeps the session cookie. Any loopback or https redirect URI works, because
   you read the code from the `Location` header.
3. Call the server:

```sh
npx -y @modelcontextprotocol/inspector --cli http://localhost:3000/mcp --transport http \
	--header "Authorization: Bearer $TOKEN" --method tools/list
npx -y @modelcontextprotocol/inspector --cli http://localhost:3000/mcp --transport http \
	--header "Authorization: Bearer $TOKEN" --method tools/call --tool-name search_recipes \
	--tool-args-json '{"query":"salad"}'
```

To sign in from the Inspector UI or from Claude, the server needs a public https
host:

1. Run `ngrok http 3000` and copy the host that ngrok prints, for example
   `abc123.ngrok.app`.
2. Start the app with that host: `NGROK_HOST=abc123.ngrok.app bin/dev`.
3. Run `npx @modelcontextprotocol/inspector`. Choose the Streamable HTTP
   transport, enter `https://abc123.ngrok.app/mcp`, and connect. The Inspector
   registers itself, opens the consent screen and stores the token.
4. In Claude, add a custom connector with the same URL.

Without `NGROK_HOST`, the issuer is `http://localhost:3000`. A token issued for
one host is refused on the other, because its `resource` differs.

## Tests

| File | Covers |
|---|---|
| `test/integration/mcp_endpoint_test.rb` | the challenge, refused tokens, `initialize`, `tools/list`, GET, refresh rotation |
| `test/integration/mcp_read_tools_test.rb` | `search_recipes`, `get_recipe`, another user's recipe |
| `test/integration/mcp_recipe_writes_test.rb` | `save_recipe` with the limit, retries and images, `update_recipe` |
| `test/integration/mcp_import_and_shopping_test.rb` | `import_recipe_from_url`, `add_to_shopping_list` |
| `test/integration/mcp_end_to_end_test.rb` | the whole flow from discovery to disconnect |
| `test/services/mcp_server/tool_contract_test.rb` | `McpServer::TOOLS` and the tool metadata |
| `test/controllers/connected_apps_controller_test.rb` | the Settings section and disconnect |
