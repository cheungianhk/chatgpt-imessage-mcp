<p align="center">
  <img src="app/icon.png" width="128" alt="iMessage MCP icon">
</p>

<h1 align="center">ChatGPT iMessage MCP</h1>

A macOS MCP server for ChatGPT and Dot, connected through a private OpenAI
Secure MCP Tunnel. Search selected Messages conversations and send replies when
explicitly enabled. Local stdio clients, including Claude, are also supported.

This is an independent source distribution derived from
[shivgodhia/imessage-mcp](https://github.com/shivgodhia/imessage-mcp).
See [upstream attribution](UPSTREAM.md). No account, tunnel, API key, or message
data is included; each user connects their own Mac and account.

**Privacy:** the bridge runs on your Mac, but content it returns to an AI client is
provided to that client’s service for model processing. This is not an entirely offline or
on-device AI workflow. Messages, contact names and requested images can become
model input. The bridge itself makes no direct network calls.

## Security defaults and migration

New and missing configurations grant access to **no conversations** and disable
sending. Invalid configuration types, unknown keys and invalid send modes stop
operations with an error.

This fork is distributed as source. Build it locally; there is currently no
signed or notarized binary release of this fork. The original project’s binaries
do not contain this fork’s changes. These safeguards are not a security guarantee.

Existing users must review their configuration:

- An empty or missing `allowed_chats` list now grants no access. Access to every
  conversation requires the explicit `"allow_all_chats": true` setting.
- Permission lists accept conversation identifiers, complete phone numbers
  including country codes, and email addresses. **Contact and group display
  names no longer grant permissions.** Use a group's `chat_identifier` instead.
- Phone numbers retain their full country code. A local ten-digit number does
  not match an international number by suffix.
- Existing valid `"send": "allow"` settings still enable sending without this
  app's confirmation. Change to `"off"` or `"confirm"` as appropriate.
- Rebuilds may require granting Full Disk Access again. Installing a different
  release binary replaces these local fixes with that release's behavior.

## Build and install this source

Requires macOS 12 or later, a working Xcode/Swift toolchain, and an MCP client
such as ChatGPT/Dot (through a private tunnel) or Claude. Review the source and scripts before running them.

```sh
swift test
scripts/build.sh
```

The second command builds `build/iMessage MCP.app`. Move it to Applications,
then run the setup command below for ChatGPT/Dot (or use `--client claude`):

```sh
"/Applications/iMessage MCP.app/Contents/MacOS/imessage-mcp" setup --client dot
```

Opening the app asks which client to configure. Configure the permitted
conversations before enabling Full Disk Access in System Settings > Privacy & Security.

You can also use `scripts/build.sh --install` to build, copy to Applications
and prepare Dot setup. This command replaces an existing app at that location.
Without a Developer ID certificate the build is signed ad hoc for local use.

**Full Disk Access is broad.** The operating-system permission is not restricted
to the selected chats. The application enforces those restrictions in its own
code. Keep the app and its configuration under your control. macOS may attribute
terminal-launched processes to their launching terminal app. If access is still
denied, grant that terminal app Full Disk Access, quit and reopen it, then restart
the tunnel. This also grants access to other commands run by that terminal.
See [permission troubleshooting](docs/dot.md#disconnect-and-troubleshoot).

## Dot / ChatGPT

See [the Dot connection guide](docs/dot.md) for private tunnel setup, permissions,
verification and teardown. Dot uses a separate config at
`~/.config/imessage-mcp/dot/config.json`. The MCP remains stdio-only; the official
OpenAI tunnel client provides the remote transport. No public listener is added.

If SwiftPM is unavailable, `scripts/build-local.sh` builds a signed app for this
Mac using `swiftc` and Python 3. Set `IMESSAGE_MCP_SDK` to a compatible SDK if needed.

## Options

`~/.config/imessage-mcp/config.json` is read on every call. A restrictive example:

```json
{
  "allowed_chats": ["+15551230001", "landlord@example.com", "chat777"],
  "allow_all_chats": false,
  "send": "off",
  "always_allow_send": []
}
```

- `allowed_chats`: conversations the client may list, read, search, retrieve
  attachments from, or send to. Empty means none. Group IDs are case-sensitive;
  phone formatting is ignored but country codes are preserved. Email addresses
  compare case-insensitively.
- `allow_all_chats`: boolean, default `false`. Setting `true` explicitly exposes
  all conversations and permits new recipients when sending is enabled. It
  cannot be combined with a non-empty `allowed_chats` list.
- `send`: exactly `"off"` (default), `"confirm"` or `"allow"`. `off` disables
  sending. `confirm` requires the app's native confirmation. `allow` relies on
  the calling client's approval policy and has no independent app confirmation.
- `always_allow_send`: stable conversation identifiers that skip the app dialog
  in `confirm` mode. Leave empty to review every message. The dialog's Always
  Allow button adds the selected conversation. This never overrides `send: off`
  or conversation access restrictions.

To discover group identifiers, you may temporarily set `allow_all_chats` to
`true` with `send` set to `off`, run `list_chats`, then replace that access with
specific identifiers. A shell call can list them locally without submitting the
results to an AI client. Do not use names as entries in permission lists.

Conversation permissions apply to the conversation, not a frozen membership
list. Review group members before sending sensitive information.

## Tools

| Tool | What it does |
| --- | --- |
| `get_status` | Checks configuration without reading messages. |
| `list_chats` | Lists permitted conversations, names, unread counts and previews; page with `offset`. |
| `read_chat` | Reads a permitted conversation by identifier, number, email or name. |
| `search_messages` | Searches permitted messages. |
| `new_messages` | Returns permitted messages since a cursor or time window. |
| `send_message` | Sends text when configuration and applicable approvals permit it. |
| `get_attachment` | Returns an image, or a file path and type for other attachments. |

Display names can help find a conversation within the permitted set. They do
not grant authorization. Numeric inputs must be finite JSON numbers; IDs and
limits must be non-negative integers within the exact JSON integer range.

Attachments must be regular files beneath `~/Library/Messages/Attachments`.
Symlinks in that folder or its children are rejected. Image inputs are limited
to 20 MiB and downscaled before being returned. This may reject older attachments
that Messages references elsewhere on disk.

The app cannot mark messages as read, react, edit, unsend or send attachments.
Database access is read-only. There are no third-party package dependencies.

## Sending and untrusted messages

Incoming messages can contain instructions intended to manipulate an AI.
Treat them as data. An untrusted-content notice is not a security boundary.
Use a narrow conversation list and keep sending disabled unless needed.

In `confirm` mode, the native dialog displays the entire recipient and message
in a selectable, scrollable view. No text is truncated. Messages over 65,536
UTF-8 bytes or containing NUL characters are rejected. Return defaults to
Don't Send, and the dialog expires without sending after five minutes
(30 seconds in Dot mode to leave time within the tunnel deadline).

The client's own tool approval remains a separate control. Review its settings
and require approval for each send. `allow` mode and `always_allow_send` remove
an independent safeguard and should only be used deliberately.

## Use from a shell or Claude Code

```sh
alias imsg='"/Applications/iMessage MCP.app/Contents/MacOS/imessage-mcp"'
imsg check
imsg call list_chats '{"unread_only": true}'
imsg call read_chat '{"chat": "chat777", "limit": 50}'
```

Shell sends ask `Send? [y/N]` in the terminal. A script must explicitly pass
`--yes`; this bypasses the prompt but never overrides `send: off` or chat
restrictions. macOS may require Full Disk Access for the terminal app too.

```sh
claude mcp add --scope user imessage -- "/Applications/iMessage MCP.app/Contents/MacOS/imessage-mcp"
```

## Optional future binary releases

No binary is published with this source distribution. If a signed release is
published in this fork later, it is separate from the source you reviewed. The installer
requires a pinned version, SHA-256 digest and expected Apple developer Team ID
from an independently trusted release record. It checks the digest before
mounting, verifies the app's signature, bundle identity and version, and requires
Gatekeeper approval before installing or executing it. It refuses to replace an
existing installation. It does not use the mutable `latest` download.

Review a saved `install.sh` before executing it. Set `IMESSAGE_MCP_VERSION`,
`IMESSAGE_MCP_SHA256` and `IMESSAGE_MCP_EXPECTED_TEAM_ID`, then run `sh install.sh`.
If trustworthy expected values are unavailable, build the reviewed source.
Do not derive the expected checksum or signing identity from an untrusted download.
Signature and notarization checks do not establish source-to-binary equivalence
or guarantee that a release includes these fixes.

## Disconnect Claude

The following command only removes the Claude registration; it does not disconnect
a Dot tunnel. For Dot, stop the tunnel helper and remove the private plugin/tunnel
as described in [the Dot guide](docs/dot.md).


```sh
"/Applications/iMessage MCP.app/Contents/MacOS/imessage-mcp" uninstall
```

Quit Claude, move the app to the Trash, and revoke its Full Disk Access and
Automation permissions in System Settings. The options file is retained.

## Development

Tests use throwaway databases and a fake sender. `swift test` requires a working
Swift Package Manager and XCTest installation. Installer rejection tests can
be run with `python3 Tests/InstallerTests.py`; they use mocked external commands.

`scripts/build.sh --dmg` packages and notarizes a build with your Developer ID
and App Store Connect credentials. `--release` also publishes it to GitHub.
The icon is drawn by `app/make_icon.swift`.

For a source-only package, commit the reviewed files, then run
`scripts/package-source.sh`. It archives only committed files and runs the
publication checks first. See [publishing guidance](docs/publishing.md).

## License

MIT. Not affiliated with Apple, OpenAI or Anthropic. iMessage is a trademark of Apple Inc.
