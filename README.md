# PeekAppSDK

This is a library to help with authenticating requests to and from PeekPro when
writing apps.

## Development commands

Run these from the repo root. `make help` lists them.

- `make setup`: install the dependencies (`mix setup`).
- `make deps`: get the dependencies (`mix deps.get`).
- `make audit`: run `mix hex.audit`. It fails when a locked package has a security advisory or a retired version.
- `make fmt`: format the code (`mix format`).
- `make fmt-check`: fail when the code is not formatted (`mix format --check-formatted`).
- `make lint`: run `mix credo`.
- `make test`: run the tests (`mix test`).
- `make coverage`: run the tests with coverage (`mix coveralls.lcov`). It fails below 100% and writes `cover/lcov.info`.
- `make compile`: compile in the test env with warnings as errors.
- `make assets-check`: rebuild the JS bundles (`mix assets.build`). It fails when the committed bundles are not up to date.
- `make ci`: run the same checks as the CI workflow (`.github/workflows/test.yml`), in the same order: `deps`, `audit`, `assets-check`, `fmt-check`, `lint`, `coverage`.
- `make all`: run `fmt`, then `ci`.

## Configuration

### Basic Configuration

```elixir
config :peek_app_sdk,
  peek_app_secret: "APP_SECRET",
  peek_app_id: "APP_ID",
  peek_api_base_url: "https://apps.peekapis.com/",
  peek_api_key: "API_KEY"
```

### Multiple Application Configurations

PeekAppSDK supports multiple configurations, allowing different applications to use their own credentials through a centralized configuration structure:

```elixir
# Default configuration
config :peek_app_sdk,
  peek_app_secret: "DEFAULT_SECRET",
  peek_app_id: "DEFAULT_APP_ID",
  peek_api_base_url: "https://apps.peekapis.com/",
  peek_api_key: "DEFAULT_API_KEY",
  # Centralized app configurations
  apps: [
    project_name: [peek_app_id: "project_name_APP_ID", peek_app_secret: "project_name_APP_SECRET"],
    another_app: [peek_app_id: "ANOTHER_APP_ID", peek_app_secret: "ANOTHER_APP_SECRET"]
  ]
```

Then use the application identifier when calling PeekAppSDK functions:

```elixir
# Using default configuration
PeekAppSDK.query_peek_pro("install_id", "query { test }")

# Using application-specific configuration
PeekAppSDK.query_peek_pro("install_id", "query { test }", %{}, :project_name)
```

Note that `peek_api_base_url` and `peek_api_key` are always taken from the default configuration.

### Registry hosts for `query_platform/4`

`PeekAppSDK.query_platform/4` sends a request only to a registry host over `https`.
The built-in hosts are `apps.peek.com` and `stage.apps.peek.com`.
For any other URL it sends nothing, logs the host and returns `{:error, :host_not_allowed}`.

To add hosts, for example a local registry behind an ngrok tunnel, set
`PEEK_REGISTRY_EXTRA_HOSTS` to a comma-separated list of hosts. It is empty by default.

```sh
export PEEK_REGISTRY_EXTRA_HOSTS="my-registry.ngrok.app"
```

The host must match in full, without case. A subdomain of a listed host does not match.

### Restricting paths to known addresses

`PeekAppSDK.Plugs.IPAllowlist` limits configured paths to a list of client addresses. It is for
server-to-server endpoints whose callers have known addresses. A request from another address gets
`403` with `{"error":"Forbidden"}`. With no rules configured, the plug does nothing.

Add the plug to the endpoint of the app, before `Plug.Parsers`, so that a refused request is not
parsed and does not reach authentication:

```elixir
plug PeekAppSDK.Plugs.IPAllowlist
```

Then configure the rules, for example in `config/runtime.exs`:

```elixir
config :peek_app_sdk, PeekAppSDK.Plugs.IPAllowlist,
  client_ip_header: "fly-client-ip",
  rules: [
    {"/registry/api/*", ["192.0.2.10", "192.0.2.11"]},
    {["/peek-pro/api/on-booking-change"], ["192.0.2.10"]}
  ]
```

Behind a proxy, `client_ip_header` must name the header that the proxy sets with the client address
(`fly-client-ip` on Fly.io). Use `enforce: false` to log the requests that a new rule would refuse
without refusing them. The module documentation describes the rules, the wildcard, path comparison
and the limits.

### Iframe origins for `allow_peek_iframe/2`

`plug :allow_peek_iframe` sets `content-security-policy: frame-ancestors`. By
default it is `frame-ancestors 'self' *`: each site can put your app in an
iframe.

To allow only the platform backoffices, set `:restrict_frame_ancestors` to
`true`. The header is then `'self'`, the platform origins and the origins that
you add:

| Platform | Origins |
|----------|---------|
| Peek | `https://*.peek.com`, `https://*.peeklabs.com` |
| ACME | `https://*.acmeticketing.com` (prod), `https://*.acmeticketing.net` (sandboxes), `https://*.acmeticketing.dev` (local stacks) |
| CNG | `https://*.connectngo.com`, and `https://*.connectngo-<env>.com` for `staging`, `demo`, `qa` and `training` |

To add origins without a new SDK release, set `:extra_frame_ancestors`. The
plug adds them only when the restriction is on. It reads both values on each
request, so you can set them in `config/runtime.exs`:

```elixir
config :peek_app_sdk, :restrict_frame_ancestors, true
config :peek_app_sdk, :extra_frame_ancestors, ["https://partner.example.com"]
```

`:restrict_frame_ancestors` must be `true`, `false` or `nil` (the same as
`false`). Each extra origin must be `https://<host>` with an optional port, or
`http://localhost` / `http://127.0.0.1` with an optional port. A wildcard, a
path or a trailing `/` raises `ArgumentError`. The SDK checks both values when
it starts, also when the restriction is off, so a bad value stops the boot of
your app.

Before you turn on the restriction, make sure that each page that puts your
app in an iframe is on one of these origins. A page on another origin, for
example a customer domain, shows an empty frame.

## Some setup tips:

- `import PeekAppSDK.Plugs.PeekAuth` in router
- `plug :set_peek_install_id` can be used for routes that need to verify a peek
  request. This will set a `peek_install_id` prop in the `assigns` of the `conn`
- `live_session :some_live_view_session_scope, on_mount: {PeekAppSDK.Plugs.PeekAuth, :set_install_id_for_live_view}` will set the
  `peek_install_id` on the Socket for live view usage.
- `plug :require_signed_install_webhook` can be used on the route that gets the
  install webhook. It reads the token only from the `X-Peek-Auth: Bearer <token>`
  header and lets the request through only when the token `sub` is equal to the
  `install_id` in the request body. Otherwise it returns 401 and halts. Its
  `config_id` option is an atom key under the `:apps` config:

  ```elixir
  pipeline :install_webhook do
    plug :accepts, ["json"]
    plug :require_signed_install_webhook, config_id: :project_name
  end
  ```

## Tailwind CSS Configuration

To use PeekAppSDK's Tailwind styles in your application:

1. make sure hero-icons is in your deps:

```elixir
  {:heroicons, github: "tailwindlabs/heroicons", tag: "v2.1.1", sparse: "optimized", app: false, compile: false, depth: 1}
```

2. In your application's `assets/tailwind.config.js`, extend the configuration:

```javascript
// Import PeekAppSDK's Tailwind config
const path = require('path')

const peekSDKConfig = require('../../../deps/peek_app_sdk/assets/tailwind.config.js')
const sdkConfig = peekSDKConfig({
  heroiconsPath: path.join(__dirname, '../deps/heroicons/optimized')
})

module.exports = {
  content: [
    './js/**/*.js',
    '../lib/project_name_web.ex',
    '../lib/project_name_web/**/*.*ex',
    '../lib/project_name_web/controllers/**/*.html.heex',
    // add one of the following line, adjust to your needs
    '../deps/peek_app_sdk/lib/peek_app_sdk/**/*.*ex', // this is if you are in a single elixir app
    '../../../deps/peek_app_sdk/lib/peek_app_sdk/**/*.*ex' // this is if you are in an umbrella app
  ],
  theme: {
    extend: {
      ...sdkConfig.theme.extend
    }
  },
  plugins: [...sdkConfig.plugins]
}
```

This will ensure your application includes all the necessary styles for PeekAppSDK components.

## JavaScript Integration

To use PeekAppSDK's JavaScript hooks in your Phoenix LiveView application, add this to your `assets/js/app.js` file:

```javascript
// Import PeekAppSDK hooks
import PeekAppSDKHooks from "peek_app_sdk"

// If you don't have any other hooks:
let liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: PeekAppSDKHooks
})

// If you have other hooks, merge them:
let Hooks = {
  ...PeekAppSDKHooks,
  // your other hooks here
}

let liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: Hooks
})
```

The import works because PeekAppSDK includes a `package.json` file that tells Node.js where to find the JavaScript hooks.

## Odyssey UI Components Integration

PeekAppSDK includes Odyssey UI components that provide rich interactive elements for your Phoenix LiveView applications. To integrate these components:

### 1. Add the Odyssey UI Components Import

In your Phoenix web module (e.g., `lib/your_app_web.ex`), add the import to both the `html` and `live_view` functions:

```elixir
def html do
  quote do
    use Phoenix.Component
    import PeekAppSDK.UI.Odyssey  # Add this line
    import YourAppWeb.CoreComponents
    # ... other imports
  end
end

def live_view do
  quote do
    use Phoenix.LiveView,
      layout: {YourAppWeb.Layouts, :app}

    import PeekAppSDK.UI.Odyssey  # Add this line
    import YourAppWeb.CoreComponents
    # ... other imports
  end
end
```

### 2. Include Odyssey Web Components JavaScript

In your `assets/js/app.js` file, add the Odyssey web components:

```javascript
// Import Odyssey web components (required for UI components to work)
require('../../deps/peek_app_sdk/priv/static/odyssey_web_components.min.js');

// Import PeekAppSDK hooks
import peekAppSDK from "peek_app_sdk"

const Hooks = {
  ...peekAppSDK
}

let liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: Hooks
})
```

### 3. Include Odyssey Styles

In your `assets/css/app.css` file, add the Odyssey assets to your Tailwind sources:

```css
@import "tailwindcss/base";
@import "tailwindcss/components";
@import "tailwindcss/utilities";

@source "../css";
@source "../js";
@source "../../lib/your_app_web";
@import "../../deps/peek_app_sdk/assets/odyssey/odyssey_web_components.css";
@source "../../deps/peek_app_sdk/assets";  /* Add this line */
```

### 4. Using Odyssey Components

Once integrated, you can use Odyssey components in your LiveView templates:

```heex
<.form for={@form} phx-change="activity_changed">
  <.odyssey_activity_picker
    install_id={@app_installation_id}
    field={@form[:activity_id]}
  />
</.form>
```

The activity picker component will automatically handle activity selection and update the form field when activities are chosen.

### Updating Odyssey Components

Simply update odyssey_web_components.js and odyssey_web_components.css in your assets folder and run `mix assets.deploy` and get merged into main. When upstream apps run a mix deps.update peek_app_sdk they'll get the updated odyssey assets.

# PeekAppSDK Metrics

This document describes how to use the metrics functionality in the PeekAppSDK.

## Basic Usage

The PeekAppSDK provides a simple function for tracking metrics:

- `track/2` - Track any event with flexible payload

## Using `track`

The `track/2` function provides a simple and flexible way to track events with any fields you need. It takes an event ID and a map of fields, and sends them directly to the metrics service without any validation or transformation.

### Parameters

- `event_id` - The ID of the event to track (e.g., "app.install", "user.login")
- `payload` - A map containing any fields you want to include in the event

### Basic Example

```elixir
PeekAppSDK.Metrics.track("app.install", %{
  anonymousId: "partner-123",
  level: "info"
})
```

### Full Example with Common Fields

```elixir
PeekAppSDK.Metrics.track("app.install", %{
  # Required
  anonymousId: "partner-123",
  level: "info",

  # Optional, useful for additional metrics features
  usageDisplay: "New App Installs",
  usageDetails: "Bob's Surf",
  postMessage: "Bob's Surf installed",

  # Optional, useful for data analysis
  userId: "user-456",
  idempotencyKey: "unique-key-789",

  context: %{
    channel: "web",
    userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
    sessionId: "session-123",
    timezone: "America/Los_Angeles",
    ip: "192.168.1.1",
    page: "/install",
    screen: %{
      height: 1080,
      width: 1920
    }
  },

  customFields: %{
    "partnerId" => "partner-123",
    "partnerName" => "Bob's Surf",
    "partnerIsTest" => false
  }
})
```

## Flexibility

The `track/2` function is designed to be as flexible as possible. You can include any fields you need in the payload, and they will be sent directly to the metrics service. This allows you to track custom events with any data structure you need.

```elixir
PeekAppSDK.Metrics.track("custom.event", %{
  anonymousId: "user-123",
  someCustomField: "custom value",
  nestedData: %{
    key1: "value1",
    key2: "value2"
  },
  arrayData: [1, 2, 3]
})
```

## Common Field Names

While the `track/2` function doesn't enforce any specific field names, here are some common field names that are used in the metrics service:

| Field Name       | Description                                              |
| ---------------- | -------------------------------------------------------- |
| `anonymousId`    | Identifier for the event (usually partner ID or user ID) |
| `level`          | Event level (e.g., "info", "error")                      |
| `usageDisplay`   | Display name for usage metrics                           |
| `usageDetails`   | Details for usage metrics                                |
| `postMessage`    | Message to post with the event                           |
| `userId`         | User ID associated with the event                        |
| `idempotencyKey` | Key to prevent duplicate events                          |
| `context`        | Contextual information about the event                   |
| `customFields`   | Custom fields to include with the event                  |

## Common Event Types

Here are some common event types that are used in the metrics service:

- `app.install` - App installation
- `app.uninstall` - App uninstallation
- `user.login` - User login
- `user.logout` - User logout
- `app.error` - Application error


## PostHog Tracking

You can route events to a PostHog project of your choosing by configuring a project API key. When configured, the SDK will handle identification on install and attach useful partner/app context to every PostHog event you send.

### Configuration

Add your PostHog project key to your config (typically only in non-VCS env files):

```elixir
config :peek_app_sdk,
  posthog_key: "phc_your_posthog_project_key"
```

If `posthog_key` is not configured, PostHog calls are no-ops.

Events go to `https://us.i.posthog.com` by default. To send them to another
PostHog-compatible host, for example a local mock, set `posthog_base_url`:

```elixir
config :peek_app_sdk,
  posthog_base_url: System.get_env("POSTHOG_HOST")
```

A `nil` or blank value keeps the default.

### What this enables

- Identify on install: When you call `PeekAppSDK.Metrics.track_install/2` with a partner map, the SDK will:
  - Send an Identify-like event to PostHog (`event: "$set"`) that sets person properties:
    - `name`, `is_test`, and `platform`
  - Then capture the `app.install` event.
- PostHog event capture: Use the partner variant to send events directly to PostHog:

```elixir
# Platform is optional - defaults to "peek"
partner = %{external_refid: "partner-123", name: "Bob's Surf", is_test: false}
PeekAppSDK.Metrics.track(partner, "order.purchased", %{order_total: 129_00})

# Or specify platform explicitly for non-peek partners
partner = %{external_refid: "partner-456", name: "CNG Partner", is_test: false, platform: "cng"}
PeekAppSDK.Metrics.track(partner, "order.purchased", %{order_total: 129_00})
```

The SDK automatically includes these properties on every PostHog capture:

- `distinct_id` - Prefixed as `"#{platform}-#{partner.external_refid}"` (e.g., "peek-partner-123", "cng-partner-456").
- `partner_id`, `partner_name`, `partner_is_test`
- `app_slug` (your `peek_app_id`)
- `platform` (from the partner map, defaults to "peek")

### Notes

- The non-partner `PeekAppSDK.Metrics.track/2` continues to send to Ahem.
- Use `PeekAppSDK.Metrics.track(partner, event_id, payload)` to route events to PostHog.
