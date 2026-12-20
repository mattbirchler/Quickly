# API connections

## Save an API for later

1. Open **Settings → Connections**, or type **api** in Quickly. Choose **Add API** if you already have a connection.
2. Give the API a name and enter an HTTPS endpoint, such as `https://api.example.org/v2` or `https://api.example.org/v2/items`. You can include a link to public documentation. Check the host carefully. This is where Quickly will send authenticated requests when you use the API.
3. Choose an access method. **Bearer** adds the prefix for you. **Authorization** uses the whole supplied header value. **X-API-Key** sends the key in that header. **No key** works for public data. Use a scoped key and enter it only in the secure field.
4. Click **Continue**. Describe what the API can do and list practical uses, one per line. With a public documentation URL, **Suggest from docs** sends the public document to Claude to draft empty fields. Review the suggestions before saving. Optional topics like `orders, shipments` help the launcher match questions.
5. Click **Save API**. Your connection stays in the list until you need it. Saving never contacts the API, calls Claude, starts a build or changes Home. **Edit details** lets you update the context later without replacing your key.

Quickly keeps keys in the Mac’s Keychain. When you use a connection, Claude Code receives your request, connection name, endpoint, description, examples and any public docs. Keep credentials out of these fields. For a service without public docs, describe the supported methods and routes so Quickly can plan requests. Documentation can be public HTML, Markdown or OpenAPI over HTTPS. Use a final URL with no redirects, query string or fragment.

## Use a saved connection

Choose **Use…** on a saved API. Select any additional APIs you want to include. Choose **Ask** for a text answer or **Build Skill** for a reusable panel. You can also type `api` followed by a request in the launcher.

For example, you might ask for a dashboard comparing open orders from two stores, with a warehouse picker and a daily chart. Click **Watch** to see progress in Activity. Review the routes and controls before running. A panel can publish a Home widget that you pin from the panel or with **⌘K → Pin Widget to Home**.

## One-time questions

Ask a question in the launcher with the connection’s name or topics, or choose **Use… → Ask** in Connections. A direct question takes precedence over a saved panel for that service. The answer card shows progress, offers Copy and closes with Escape. No skill is created. Ask for a widget or panel explicitly when you want a reusable interface.

Quickly asks Claude Code to propose up to five GET routes using the public documentation. Inspect the routes on first use. To allow them once, turn off **Remember these routes for future questions**. Saved question grants are separate from skill grants. Reset both with **Connections → … → Revoke Read Permissions**.

Quickly resolves named records locally and can use a returned identifier in a later request to the same service. A second tools-disabled Claude request receives the question, route templates, and a description of the response fields and types. Field names may themselves be account-specific. Quickly selects values, calculates aggregates and formats the final text locally. If a name is ambiguous or the data cannot be matched, try a more specific question.

## Manifest

Add named requests to a panel’s `skill.json`. Connection names must match the names on this Mac. An exported skill carries its route definitions. Each recipient sets up their own connections and permissions.

```json
{
  "schemaVersion": 1,
  "contract": 1,
  "id": "order-summary",
  "version": 1,
  "title": "Orders",
  "description": "Count orders from both stores over a rolling period",
  "runner": "panel",
  "entry": "index.html",
  "panel": { "width": 360, "height": 200, "position": "center", "transparent": false },
  "parameters": [{ "name": "days", "type": "integer", "default": 7, "min": 1, "max": 90 }],
  "summaryTemplate": "Show orders for {days} days",
  "examples": ["How many orders did we get in the last 7 days?"],
  "risk": "medium",
  "permissions": [],
  "needsAdmin": false,
  "requests": [
    { "name": "east", "connection": "East", "method": "GET", "path": "/v1/count?days={days}" },
    { "name": "west", "connection": "West", "method": "GET", "path": "/orders/summary?days={days}" }
  ]
}
```

Each path starts with a slash. Use placeholders for path segments and query values. Pass unencoded strings, numbers or booleans. The bridge encodes each value and rejects missing or unexpected names. A panel may declare up to 24 requests. Connected panels cannot use a direct network allowlist or a companion shell script.

## Panel

This example assumes two fictional endpoints that return a number in `count`. Put the code in the skill’s `index.html` and adapt the UI, response validation and calculations to the actual services.

```html
<!doctype html>
<style>
  body { color-scheme: light dark; background: Canvas; color: CanvasText; padding: 14px }
  output { display: block; margin: 12px 0; font-size: 24px; font-weight: 600 }
</style>
<label>Days <input id="period" type="number" min="1" max="90"></label>
<output id="result" aria-live="polite"></output>
<button id="pin" disabled>Pin to Home</button>
<script>
const period = document.getElementById("period")
const output = document.getElementById("result")
const pin = document.getElementById("pin")
period.value = quickly.args.days
async function load() {
  const days = Number(period.value)
  pin.disabled = true
  period.disabled = true
  output.textContent = "Loading…"
  try {
    if (!Number.isInteger(days) || days < 1 || days > 90) throw Error("Choose 1 to 90 days.")
    if (quickly.preview) {
      output.textContent = "Sample · 82 orders"
      return
    }
    const east = await quickly.request("east", {days})
    const west = await quickly.request("west", {days})
    if (![east.count, west.count].every(Number.isFinite)) throw Error("Counts unavailable.")
    const value = (east.count + west.count).toLocaleString()
    output.textContent = value + " orders"
    await quickly.widget({title: "Orders · " + days + "d", value, detail: "Both stores", inputs: {days}})
    pin.disabled = false
  } catch (error) {
    if (quickly.isWidget) throw error
    output.textContent = String(error)
  } finally {
    period.disabled = false
  }
}
period.onchange = load
pin.onclick = () => quickly.pinWidget()
load()
</script>
```

## Runtime contract

- `quickly.request(name, params, body?)` returns parsed JSON, or null for an empty response. Failed requests reject. Quickly attaches credentials only to the configured origin, refuses redirects and limits responses to 4 MB. WebKit receives the result. Treat it as untrusted data and use textContent for display.
- The user approves the declared GET routes together per connection and skill version. Variable values can change. A panel can combine data from all approved connections. Review the code before granting access. Use **Connections → … → Revoke Read Permissions** to reset access.
- POST, PUT, PATCH and DELETE each require a fresh native confirmation showing the destination, route and optional JSON body. Initiate writes only from an explicit user action. JSON objects and arrays up to 64 KB are supported.
- `quickly.preview` is true during review and build checks. Show labeled examples and skip API requests.
- `quickly.widget({title, value, detail?, points?, inputs?})` publishes a summary. Format the value as a string. Supply up to 366 numeric points to draw a trend. Use declared parameters in `inputs` to preserve the selected filters. Pinning saves the title, skill version and validated inputs. Keep sensitive values out of them.
- `quickly.isWidget` is true during Home refreshes. Load immediately, publish once and skip all other work. Only approved reads are available. Quickly allows up to 12 requests and 30 seconds. Home refreshes on opening when the cached result is older than five minutes. A changed skill needs to be opened and pinned again.
- `quickly.options(parameter, values)` reports every value a declared text parameter can take, such as `[{value: "comfort-zone", label: "Comfort Zone"}]`. Quickly saves the list in `known-values.json` and gives it to the launcher's router, so "Comfort Zone downloads" fills in the show instead of guessing. Call it after loading the list in a live run. Previews are ignored. Put the value the panel actually used in widget `inputs`, so a pin stays on that item.
