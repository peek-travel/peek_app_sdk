# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `PeekAppSDK.Plugs.IPAllowlist`: a plug for the endpoint that limits configured paths to a list of client addresses. A request to a restricted path from another address gets `403` with `{"error":"Forbidden"}` and a warning log line. Rules are set with `config :peek_app_sdk, PeekAppSDK.Plugs.IPAllowlist, rules: [...]`; `client_ip_header` names the proxy header that carries the client address, and `enforce: false` only logs. To use it, add `plug PeekAppSDK.Plugs.IPAllowlist` to the endpoint before `Plug.Parsers`. Apps that do not add it, or that set no rules, see no change.
- `posthog_base_url` config: the base URL for PostHog `capture` and `identify` calls. It is `https://us.i.posthog.com` by default, and a `nil` or blank value keeps that default. Use it to send events to a local mock. Apps that do not set it see no change.
- `config :peek_app_sdk, :restrict_frame_ancestors` — set it to `true` to limit `PeekAppSDK.Plugs.PeekAuth.allow_peek_iframe/2` to the platform origins. The header is then `content-security-policy: frame-ancestors 'self'`, the Peek, ACME and CNG backoffice origins, and the `:extra_frame_ancestors` origins. It is off by default: the header stays `frame-ancestors 'self' *`. A value that is not `true`, `false` or `nil` raises `ArgumentError`, when the SDK starts and on each request.
- `config :peek_app_sdk, :extra_frame_ancestors` — a list of origins that `allow_peek_iframe/2` adds when the restriction is on. Each origin must be `https://<host>` with an optional port, or `http://localhost` / `http://127.0.0.1` with an optional port. Another value raises `ArgumentError`, when the SDK starts and on each request, also when the restriction is off. It is empty by default.
- `PeekAppSDK.Plugs.PeekAuth.platform_frame_ancestors/0` returns the platform origins that the plug allows when the restriction is on.
- `PeekAppSDK.Plugs.PeekAuth.frame_ancestors/0` returns the sources that the plug allows after `'self'`: `["*"]` by default.

### Upgrading

- No change is necessary. An app that does not set `:restrict_frame_ancestors` keeps `frame-ancestors 'self' *`.
- Before an app turns on the restriction, make sure that each page that puts the app in an iframe is on a platform origin or in `:extra_frame_ancestors`.

## [2026-11-09]

### Added

- `PEEK_REGISTRY_EXTRA_HOSTS` environment variable: a comma-separated list of extra hosts for `query_platform/4`, for example a local registry behind ngrok. It is empty by default.
- `PeekAppSDK.Client.registry_hosts/0` returns the hosts that `query_platform/4` accepts.
- `PeekAppSDK.Plugs.PeekAuth.require_signed_install_webhook/2` — a function plug for the install webhook route. It reads the token only from the `X-Peek-Auth: Bearer <token>` header, verifies it with the app secret of the `:config_id` option, and compares the token `sub` to the `install_id` in the request body. When the header is missing, the token does not verify, or `sub` is not the body `install_id`, it sends a 401 `Unauthorized.` (`text/plain`) response, halts the conn and writes one warning log line (with no token and no request body). A request that passes is not changed. To use it, add `plug :require_signed_install_webhook` (after `Plug.Parsers`) to the install webhook route. Apps that do not add it see no change.

### Changed

- `PeekAppSDK.Token.verify_peek_auth/2` and `PeekAppSDK.Token.verify_client_request/2` now require the `exp` claim, and so do `PeekAppSDK.Token.verify_and_validate/2` and `validate/1`. A token with no `exp`, or with a non-numeric `exp`, is rejected: the two verify functions return `{:error, :unauthorized}`, and the `PeekAuth` and `ClientAuth` plugs don't set `:peek_install_id` for it. **Breaking** for callers that verify tokens without `exp`. Tokens made by `new_for_app_installation!/3` and `new_for_app_installation_client/2` already have `exp`.
- Fixed the `@spec` and docs of both functions to match what they return: `{:ok, install_id, claims}`.
- Response JSON keys are decoded to atoms only when the atom already exists. Other keys stay strings. This applies to every response decoded by `PeekAppSDK.Client.client/0`: `query_peek_pro/4`, `query_platform/4`, `update_configuration_status/4`, `customize_installation/3` and `get_customizations/2`, nested keys included.
- The keys `data`, `errors`, `message`, `path`, `locations`, `extensions` and `customizations` always decode to atoms.
- **Breaking:** a key that no loaded module uses as an atom now comes back as a string, for example `%{"some_key" => 1}` instead of `%{some_key: 1}`. Code that reads a key as an atom (`body.some_key`, `%{some_key: v}`) has that atom once its module is loaded. To update: read keys through code that names them as atoms, or accept string keys (for example `body[:some_key] || body["some_key"]`). Code that calls `Atom.to_string/1` on every key must handle string keys. A map can now have atom keys and string keys together: convert the keys first before you pass it to a function that needs one key type, such as `Ecto.Changeset.cast/4`.
- `PeekAppSDK.Client.query_peek_pro/4` and `PeekAppSDK.Client.query_platform/4` now log a short error line for a response that they do not accept: the service, the HTTP method, the URL path and the status code (for example `Unexpected Platform response: PUT /api/resource returned status 404`). The line no longer includes the response body, the host or the query string. The return values do not change. If you parse these log lines, update the pattern.
- **Breaking:** `PeekAppSDK.query_platform/4` sends the request only when the URL uses `https` and its host is `apps.peek.com` or `stage.apps.peek.com`. For any other URL it sends no request, logs a warning with the host and returns `{:error, :host_not_allowed}`. The host must match in full, without case.
- `mix coveralls` fails below 100% coverage (`minimum_coverage` in `coveralls.json`).

### Fixed

- `PeekAppSDK.query_platform/4` returns `{:error, reason}` when the HTTP request fails (for example `{:error, :econnrefused}`). Before, it raised a `CaseClauseError`.

### Upgrading

- An app that calls `query_platform/4` with a URL on a registry host needs no change.
- An app that calls it with another host must add that host to `PEEK_REGISTRY_EXTRA_HOSTS`, or handle `{:error, :host_not_allowed}`.

## [2026-11-03]

### Changed

- **Breaking:** stricter config validation in `PeekAppSDK.Config.get_config/1` (and `PeekAppSDK.get_config/1`). An atom identifier that has no entry under `config :peek_app_sdk, :apps`, or whose entry has no `:peek_app_id` or no `:peek_app_secret` (or a value that is not a non-blank string), or whose entry is not a keyword list, now raises `ArgumentError`. It no longer falls back to the default configuration. `get_config()` and `get_config(nil)` are unchanged. Every function that takes a `config_id` (token helpers, plugs, API calls) now raises for such an identifier.
- The `config_id` examples in `PeekAppSDK.Plugs.PeekAuth` and `PeekAppSDK.Plugs.ClientAuth` now show atom identifiers only. String and tuple identifiers were never supported.

## [2026-10-22]

### Fixed

- Rebuilt the committed `priv/static/odyssey_hooks.min.js`, which had not been rebuilt since the hooks were renamed and was out of date with `assets/js/odyssey.js`. The default export now includes `OdysseySelect` and `OdysseyProductPicker` next to `OdysseyActivityPicker`. **Breaking for named imports from the bundle:** `Hooks` is now `OdysseyHooks` and `addEventListeners` is now `addOdysseyGlobalEvents`, matching the source. Default imports (`import PeekAppSDKHooks from "peek_app_sdk"`) and imports of `assets/js/odyssey.js` are unaffected.
- Rebuilt `priv/static/odyssey_web_components.min.js` with esbuild 0.28.2. No code change, only minifier output.

### Changed

- CI fails when the committed JS bundles don't match a fresh `mix assets.build`.

## [2026-09-23]

### Added

- `PeekAppSDK.customize_installation/3` — makes an authenticated `POST /installations-api/:app_id/customizations` call to sync a customizations payload to the platform that owns an install. Returns `{:ok, body}` on 2xx, `{:error, {status, body}}` otherwise; the platform's response body is passed through unchanged. Implemented in the new `PeekAppSDK.InstallationsApi` module.
- `PeekAppSDK.get_customizations/2` — makes an authenticated `GET /installations-api/:app_id/customizations` call to read back the customizations currently persisted for an install. Same `{:ok, body}` / `{:error, {status, body}}` shape as `customize_installation/3`.

### Fixed

- `PeekAppSDK.update_configuration_status/4` was hitting a stale `/registry/installations/:app_id/:install_id/configuration_status` URL that no longer exists. Moved out of `PeekAppSDK.Metrics.Client` into `PeekAppSDK.InstallationsApi` and pointed at the current `PUT /installations-api/:app_id/configuration_status/:install_id` route. The top-level `PeekAppSDK.update_configuration_status/4` delegate is unchanged.

## [2026-04-29]

### Added

- `odyssey_toggle_button` now accepts a `layout` attr (`:inline` default, `:stacked` for vertical radio-style list). In stacked mode, options render as a full-width vertical list — each row has a radio circle SVG (filled blue when selected, outlined when not) with the option name to the right and an optional description beneath it. Options support a `description` key for stacked mode.
- Added `.ody-neutral-{0,50,100,200,250,300,350,400}` CSS helper classes for applying Odyssey neutral palette colors to text.
- Added complete set of `.ody-*` CSS classes covering H1–H3, P1–P3, Mobile Footer, and link variants across regular/medium/bold weights.

## [2026-04-27]

### Added

- `AccountUser` now includes a `locale` field (optional `String.t()`), extracted from the `"locale"` key in the JWT user claims.
- `PeekAuth` plug now assigns `peek_verified_claims` on the conn — the full verified JWT claims map — giving LiveViews and controllers direct access to raw claim data without re-parsing the token.

## [2026-03-23]

### Added

- `odyssey_select` now accepts an optional `label` attr, wrapping the component in a fieldset with label styling consistent with other Odyssey form components.
- `odyssey_select` now supports form-integrated mode when a `field` attr is provided (like `odyssey_toggle_button`). Manages a hidden input for form binding with single and multiple selection via the `multiple` attr. Standalone mode (via `on_select`) remains unchanged.

### Changed

- `odyssey_select` color dots are now only rendered when the item has a color value. Items without a color field no longer show a grey fallback dot.

## [2026-03-14]

### Added

- Added `odyssey_product_picker` component — a form-integrated product selector with "All" / "Specific" toggle and per-product checkboxes. Expects products as `%{id, name, color}` atom-keyed maps. Auto-extracts `selected_ids` from the form field value (supports maps, structs, and Ecto changesets) when not explicitly provided.
- Added `OdysseyProductPicker` JS hook for client-side checkbox ↔ hidden field sync.
- Added `odyssey_select` component — a generic dropdown LiveComponent with search/filter.
- Added product picker and select demos to the showcase app with LiveView tests.

## [2026-03-05]

### Changed

- `query_platform/4` now handles all 2xx status codes as success, returning `{:ok, body}` with the raw response body. Previously only `200` responses with a `%{data: data}` GraphQL structure were treated as success, causing non-GraphQL platform APIs (e.g. ACME) to incorrectly fall through to the error path.
- Added logging to `verify_peek_auth/2` and `verify_client_request/2` to help debug token verification failures. Warning messages now include the specific error reason and config_id context.

## [2026-02-27]

### Fixed

- `odyssey_toggle_button` with label no longer makes entire row clickable (was triggering first button when clicking anywhere on the row).
- `odyssey_tabs` active tab now has `pointer-events-none` to prevent unnecessary re-navigation when clicking the current tab.

## [2026-02-24]

### Changed

- `odyssey_activity_picker` now accepts optional `activities` list. When provided, skips GraphQL fetch and uses the passed activities directly. `install_id` is now optional (only required when `activities` not provided).
- `odyssey_tooltip` now wraps inner_block content when provided instead of showing info icon. Use `<.odyssey_tooltip text="..."><button>Click me</button></.odyssey_tooltip>` to add tooltip to custom elements.
- `odyssey_alert` icon now vertically aligns with title text instead of centering on entire content block.

## [2026-02-17]

### Added

- Added `PeekAppSDK.Client.query_platform/4` for cross-brand API querying. Accepts `install_id`, HTTP method, URL path, and body params.

## [2026-02-13]

### Added

- `query_peek_pro/4` now automatically retries on 429 rate limit errors with exponential backoff (200ms base, randomized, capped at 2s, up to 5 retries). No API changes required.

## [2026-02-12]

### Breaking

- `odyssey_alert` is now content-width by default (`flex w-fit`) instead of centered full-width. Use the new `full` attr for full-width alerts with actions pushed to the right, or `class="w-full"` for manual control.

### Added

- Added `full` attr to `odyssey_alert` for full-width alerts with dismiss/actions pushed to the right.
- PostHog now supports `platform` field in partner map (optional, defaults to "peek"). All `distinct_id` values are prefixed with platform (e.g., "peek-partner-123", "cng-partner-456"). Run `scripts/posthog_migration.js` to alias existing users before deploying.
- PostHog `identify` and `track` now set `platform` as a property.
- Added `scripts/posthog_migration.js` for migrating existing PostHog data to include platform.

### Fixed

- Fix size of color input to be a square
- Add icon button to encourage squares
- Fix design of daisy modal close button

## [2026-02-11]

### Added

- Added `odyssey_tooltip` component to the demo app showcase with examples for both default and top caret variants.
- Added optional `tooltip` and `tooltip_location` attrs to `odyssey_toggle_button` component.
- Added `location` attr to `odyssey_tooltip` supporting `top`, `bottom`, `left`, `right` (default: `top`).
- Added `dismissable` attr and `<:action>` slot to `odyssey_alert` for inline dismiss button and custom actions.
- Added `disabled` attr to `odyssey_toggle_button` to disable interaction.
- Toggle button tooltip now renders after the button group when no label is provided.
- Added `odyssey_color_input` component with blue chevron styling matching dropdown design.

## [2026-02-09]

### Changed

- **BREAKING**: `odyssey_prefix_input` component no longer applies width styling to the input field itself. Width must now be set on the parent container for full customization control.
  - Migration: Wrap the component in a container with your desired width class
    (e.g., `<div class="w-[200px] inline-block"><.odyssey_prefix_input ... /></div>`)

## [2026-01-06]

## Changed
  - Fixed bug in toggle button where changes weren't propagating correctly
    inside nested forms.
  - Fix link styling to remove underline for back button.

## [2025-12-02]

### Added
- Events can now be routed to a PostHog project of your choosing by configuring `:posthog_key`.
  - `PeekAppSDK.Metrics.track_install/2` will automatically identify the partner in PostHog on install (sets `name` and `is_test`) and then capture `app.install`.
  - `PeekAppSDK.Metrics.track/3` (partner variant) sends custom events to PostHog and automatically includes `distinct_id`, `partner_id`, `partner_name`, `partner_is_test`, and `app_slug`.

### Changed
- BREAKING: Metrics API is now partner-first for key functions:
  - `PeekAppSDK.Metrics.track/3` now expects a partner map as the first argument when routing to PostHog (`track(partner, event_id, payload)`).
  - `PeekAppSDK.Metrics.track_install/2` now expects a partner map as the first argument and will identify + capture in PostHog when configured.
  - `PeekAppSDK.Metrics.track_uninstall/2` now expects a partner map as the first argument and will capture `app.uninstall` in PostHog when configured.

Migration examples:
- Before:
  - `PeekAppSDK.Metrics.track("order.placed", %{anonymousId: partner_id, level: "info"})`
  - `PeekAppSDK.Metrics.track_install(partner_id, partner_name, is_test)`
  - `PeekAppSDK.Metrics.track_uninstall(partner_id, partner_name, is_test)`
- After:
  - `PeekAppSDK.Metrics.track(%{external_refid: partner_id, name: partner_name, is_test: is_test}, "order.placed", %{level: "info"})`
  - `PeekAppSDK.Metrics.track_install(%{external_refid: partner_id, name: partner_name, is_test: is_test})`
  - `PeekAppSDK.Metrics.track_uninstall(%{external_refid: partner_id, name: partner_name, is_test: is_test})`

Note: Legacy arities remain temporarily for compatibility but are considered deprecated and may be removed in the next major release.

### Fixed
- Cosmetic fix for the activity picker component.

## [2025-11-25]

### Changed

- Updated core Odyssey `a.btn` button link styling in `assets/components/core-components.css` to remove underlines from button links per internal design rules.

## [2025-11-24]

### Added

- Added new icon variants to `odyssey_icon`: `alert`, `warning`, `info`, `success`, `cancel`, `arrow-left`, `trashcan`, and `loading`.

## [2025-11-20]

### Added

- Added `odyssey_prefix_input` component for prefixed inputs (for example currency and percentages) in the Odyssey UI library.
  - Supports both standalone usage and `Phoenix.HTML.Form` field integration.
  - Documented and showcased in the demo app under the Forms tab with discount and percentage examples.
- Added `odyssey_date_picker` component for selecting dates with Odyssey styling and icons.
  - Supports both standalone usage and `Phoenix.HTML.Form` field integration.
  - Included in the demo app under the Forms tab with start/expiration date examples.
  - Ships with focused tests to keep Odyssey UI coverage high.

### Changed

- Updated Odyssey `.btn` disabled styles so each variant keeps its own color when disabled, instead of using DaisyUI's generic disabled background.

### Fixed

- Fixed a bug where changeset errors were being reset and not displayed by the prefix input when used with a form field; validation errors from the changeset now render correctly.

## [2025-11-11]

### Added

- Added optional `label` attribute to `odyssey_activity_picker` component
  - When a label is provided, the activity picker is automatically wrapped in a fieldset with proper label styling
  - Follows the same pattern as Phoenix core input components for consistency
  - Maintains 100% backward compatibility - existing usage without labels continues to work unchanged

### Fixed

- Toggle button no longer emits an event when clicking the already-selected option, preventing redundant LiveView events in both standalone and form-integrated usage.

## [2025-11-07]

### Added

- Added optional `label` attribute to `odyssey_toggle_button` and `odyssey_toggle_button_input` components
  - When a label is provided, the toggle button is automatically wrapped in a fieldset with proper label styling
  - Follows the same pattern as Phoenix core input components for consistency
  - Maintains 100% backward compatibility - existing usage without labels continues to work unchanged
  - Works seamlessly with both standalone and form-integrated usage

## [2025-11-04]

### Added

- Added `odyssey_toggle_button` component from Odyssey
- Created the beginning of a demo project

### Removed

- **BREAKING**: Removed core components - applications should use their own core component file from Phoenix instead of relying on shared components to make Phoenix upgrades easier

## [2025-10-15]

### Changed

- **BREAKING**: Configuration key `peek_app_key` has been renamed to `peek_api_key`
- **BREAKING**: Configuration key `peek_api_url` has been deprecated in favor of `peek_api_base_url`
  - The new `peek_api_base_url` should contain only the base URL (e.g., `"https://apps.peekapis.com"`)
  - The SDK automatically appends appropriate paths (e.g., `/backoffice-gql`) for different API endpoints
  - **Migration path**:
    - Existing apps using `peek_api_url` will continue to work for backoffice calls with deprecation warnings
    - New features like `update_configuration_status` will fail with clear migration instructions if `peek_api_url` is configured
    - Update your configuration from:

      ```elixir
      config :peek_app_sdk,
        peek_api_url: "https://apps.peekapis.com/backoffice-gql"
      ```

      to:

      ```elixir
      config :peek_app_sdk,
        peek_api_base_url: "https://apps.peekapis.com"
      ```

### Added

- Support for passing `x-peek-auth` token in request body parameters for scenarios where custom headers cannot be controlled (e.g., form submissions, third-party integrations)
  - Body parameters take precedence over headers when both are present
  - Enables authentication in form submission scenarios and legacy systems
- Configuration validation that prevents use of deprecated `peek_api_url` with new features
- Deprecation warnings when using legacy `peek_api_url` configuration for backoffice calls
- Clear error messages with migration instructions for deprecated configuration

### Fixed

- URL construction now properly handles base URLs without hardcoded paths
