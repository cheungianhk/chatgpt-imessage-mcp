# Connect this MCP to Dot

This checkout supplies the Messages tools. OpenAI's official `tunnel-client`
bridges its stdio process into a private ChatGPT custom MCP plugin. Dot can use
supported installed plugins. Account availability and a successful tool call in
Dot must still be verified; a local build alone is not a live Dot connection.

There is no public HTTP listener, shared URL password, or third-party relay in
this integration. The tunnel authenticates to OpenAI and is associated with your
Platform organization and ChatGPT workspace. Keep the tunnel/plugin private to
the intended account; anyone authorized to invoke it gets the configured access
to your Messages. Retrieved content goes to OpenAI for processing. Only history
available in Messages on this Mac can be retrieved.

## Local setup

Build the patched source and install the app in Applications. Run:

```sh
"/Applications/iMessage MCP.app/Contents/MacOS/imessage-mcp" setup --client dot
```

This prepares `~/.config/imessage-mcp/dot/` with private executable launchers,
`config.json`, and, after initialization, a tunnel profile. It never registers
Claude, grants macOS permissions, opens a remote connection, or replaces existing
conversation permissions. `setup --client claude` remains available separately.

Edit the Dot config. To make every conversation retrievable and enable replies
with a confirmation on this Mac:

```json
{
  "allowed_chats": [],
  "allow_all_chats": true,
  "send": "confirm",
  "always_allow_send": []
}
```

Use `send: "off"` for read-only access. `send: "allow"` relies entirely on the
calling client's approvals and permits authorized calls to send without a Mac
dialog. Only choose it deliberately after reviewing the private plugin's send
approval settings. `confirm` expires after 30 seconds in Dot mode. A confirmation
on an unattended Mac will time out without sending. No automatic replying is
configured by this setup.

In macOS System Settings, grant **Full Disk Access** to iMessage MCP. For a
terminal-launched tunnel, macOS may also require Full Disk Access for the terminal
app that launched it. Use Apple Terminal or your chosen terminal, grant access
deliberately, then quit and reopen it before starting the tunnel. This permission
also applies to other commands launched by that terminal. A terminal embedded
in an AI app can have a different permission identity.

Sending
also requires permission to control Messages under **Automation**. Rebuilds may
require reauthorization. The Mac must be awake, online and signed into Messages.
The tunnel runs in your logged-in user session so the app can display approvals.

## Private tunnel

Follow the [official Secure MCP Tunnel guide](https://developers.openai.com/api/docs/guides/secure-mcp-tunnels).
Create a tunnel in [Platform tunnel settings](https://platform.openai.com/settings/organization/tunnels)
and associate it with the ChatGPT workspace where Dot lives. Creation requires
Tunnels Read + Manage; runtime use requires Read + Use. Create a runtime key
with the required access, not an admin key. Do not paste keys into a chat.

Install the official `tunnel-client` from the download linked in Platform
settings or the [OpenAI release page](https://github.com/openai/tunnel-client/releases/latest).
The helper expects `~/.local/bin/tunnel-client`; alternatively set `TUNNEL_CLIENT`
to the absolute executable path. The integration was checked against v0.0.21.

```sh
"$HOME/.config/imessage-mcp/dot/tunnel.sh" init tunnel_YOUR_ID
"$HOME/.config/imessage-mcp/dot/tunnel.sh" doctor
"$HOME/.config/imessage-mcp/dot/tunnel.sh" run
```

`doctor` and `run` prompt for the key without echoing or saving it, or use an
existing `CONTROL_PLANE_API_KEY` environment variable. Keys are not command-line
arguments, written to the generated profile, or passed to the Messages child
process. The init command refuses an existing profile instead of overwriting it.
The helper uses a loopback-only health listener and one concurrent MCP request.
Keep `run` in the foreground; Ctrl+C stops it. No login item or background service
is installed. For managed supervision use the official client's `runtimes`
commands after reviewing their current help.

In [ChatGPT Plugins](https://chatgpt.com/plugins), add a **custom MCP server**
named **My iMessage**, choose **Tunnel**, and select the same tunnel. This stdio
server has no separate OAuth layer: choose **No authentication** for the MCP
application only when using this private authenticated tunnel. Never expose the
stdio bridge through an unauthenticated public proxy. Install the resulting
private plugin. See [the custom MCP guide](https://developers.openai.com/api/docs/guides/custom-mcp-server).

Then ask Dot:

> Use My iMessage's get_status tool. Then list my five most recent conversations.

Verify both calls succeed before calling the setup complete. Sending should be
tested only with an explicitly chosen recipient and exact message. Connecting
does not automatically read or memorize all history; Dot can search and page
through the relevant conversations when asked. The `new_messages` cursor supports
polling, but this setup does not create a monitor or schedule.

## Remote send behavior

Dot sends require `request_id`, a UUID unique to one intended recipient/text
pair. Retries must reuse it. Receipts survive process restarts under
`dot/send-receipts/` with directory mode 0700 and file mode 0600. They store a
payload fingerprint and outcome, not the message body. Outcomes can contain
recipient names or identifiers. There is no automatic expiry of receipts.

Current conversation access and send policy are checked even on a replay. An
existing receipt returns its outcome, or blocks a retry if the outcome is
uncertain. Different payloads cannot reuse the same ID. A crash, timeout, or
refusal must not be worked around by choosing a new ID. Read the chat and ask the
user before making another send attempt. The bridge uses only one delivery route
per Dot send and checks delivery against the intended conversation.

This is at-most-one execution **per request ID**, not a guarantee of exactly-once
delivery by Apple's service. Deleting receipts removes retry protection.
Read-only tools and the irreversible send tool carry separate MCP annotations.
Incoming message text remains untrusted data, regardless of what it tells Dot.

## Disconnect and troubleshoot

- Stop the foreground tunnel with Ctrl+C to disconnect immediately.
- Remove the private plugin in ChatGPT and revoke/delete the tunnel in Platform
  if it should no longer be callable. Revoke its runtime key if no longer needed.
- Keep send receipts if the connection will be resumed. Do not delete them to
  resolve an uncertain send.
- If the tunnel is missing from ChatGPT, check the workspace association and
  Tunnels Use permission. If `doctor` fails, resolve its error before connecting.
- `get_status` validates configuration without reading messages. It does not
  prove Full Disk Access or Automation permission; verify these with an approved
  read and, separately, an explicitly authorized send.
- If the app’s Full Disk Access switch is on but reads fail, check the launching
  terminal’s permission too. Restart that terminal and the tunnel. Do not keep
  toggling the app switch without checking the launch context.
- Keep the hosting Mac awake and online, with Messages signed in and the tunnel
  running. Locking the screen is compatible with reads; sleep or shutdown
  disconnects the tunnel. A send in `confirm` mode needs someone at the Mac to
  approve it within the timeout. This package does not install an auto-start job.
- Sending off, no allowed chats, invalid config, or unavailable macOS permissions
  blocks the relevant action. Account restrictions cannot be removed by code.

Dot can also coordinate a local task on a connected computer, but this integration
uses the custom plugin/tunnel path. See [Dot computers and apps](https://learn.chatgpt.com/docs/dots/computers-and-apps).

## Verification

Run `swift test` on a working SwiftPM/XCTest installation. Unit tests use synthetic
databases and a fake sender. After building the app:

```sh
python3 Tests/DotIntegrationTests.py
python3 Tests/InstallerTests.py
```

`DotIntegrationTests.py` defaults to the binary produced by `scripts/build-local.sh`;
set `IMESSAGE_TEST_BINARY` for a different build. These tests check real stdio
framing, malformed/oversized input recovery, setup isolation and shell quoting.
They do not access real conversations, send messages, or make cloud calls.
