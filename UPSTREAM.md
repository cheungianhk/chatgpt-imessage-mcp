# Upstream attribution

Derived from [shivgodhia/imessage-mcp](https://github.com/shivgodhia/imessage-mcp)
at commit `6948edbb69bc4719c3631abe0169acb147a38679`. The original MIT license
and copyright notice are retained in LICENSE. The app icon and bundle identifier
are inherited from that project. This fork is not affiliated with its author,
Apple, OpenAI, or Anthropic.

This distribution adds ChatGPT/Dot setup via a private stdio tunnel, restrictive
configuration defaults, stricter conversation authorization and input validation,
attachment confinement, bounded confirmations, durable send request receipts,
protocol framing checks, and installer verification.

It starts with a source-only history; no local runtime state, account credentials,
message databases, generated app bundles, or historical working files are included.
The inherited app name and bundle identifier mean installing this app can replace
an upstream installation. Back up an existing app and review its configuration
before replacing it. Do not run both builds against the same setup.
