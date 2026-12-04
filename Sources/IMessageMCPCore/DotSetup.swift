import Foundation

/// Dot consumes this MCP through a private, outbound-only Secure MCP Tunnel.
/// Separate options prevent a change for Dot from silently changing another client's access.
public enum DotSetup {
    public static var directory: String { NSHomeDirectory() + "/.config/imessage-mcp/dot" }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    @discardableResult
    public static func prepare(executable: String, directory: String = DotSetup.directory) throws -> String {
        guard executable.hasPrefix("/"), directory.hasPrefix("/"),
              !executable.contains("\0"), !directory.contains("\0") else {
            throw ToolError("Dot setup requires absolute filesystem paths.")
        }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let config = directory + "/config.json"
        try Config.createDefaultIfMissing(config)
        _ = try Config.load(config)
        let launcher = directory + "/server.sh"
        let helper = directory + "/tunnel.sh"
        let command = quote(launcher)
        let serverScript = """
            #!/bin/bash
            set -euo pipefail
            # Credentials belong to the tunnel, never the MCP subprocess.
            exec /usr/bin/env -u CONTROL_PLANE_API_KEY -u OPENAI_API_KEY -u OPENAI_ADMIN_KEY -u IMESSAGE_DB -u IMESSAGE_MCP_CONFIG \\
              \(quote(executable)) serve --dot --config \(quote(config))
            """ + "\n"
        let tunnelScript = """
            #!/bin/bash
            set +x
            set -euo pipefail
            umask 077
            client="${TUNNEL_CLIENT:-$HOME/.local/bin/tunnel-client}"
            if [[ ! -x "$client" ]]; then
              echo "Install the official OpenAI tunnel-client at $client, or set TUNNEL_CLIENT to its absolute path." >&2
              exit 1
            fi
            profile="imessage-dot"
            profile_dir=\(quote(directory + "/tunnel-profile"))
            case "${1:-}" in
              init)
                [[ $# == 2 && "$2" =~ ^tunnel_[A-Za-z0-9_-]+$ ]] || { echo "Usage: $0 init tunnel_ID" >&2; exit 2; }
                exec "$client" init --sample sample_mcp_stdio_local --profile "$profile" --profile-dir "$profile_dir" \\
                  --health-listen-addr 127.0.0.1:0 \\
                  --tunnel-id "$2" --mcp-command \(quote(command))
                ;;
              run|doctor)
                [[ $# == 1 ]] || { echo "Unexpected arguments" >&2; exit 2; }
                if [[ -z "${CONTROL_PLANE_API_KEY:-}" ]]; then
                  [[ -t 0 ]] || { echo "Set CONTROL_PLANE_API_KEY securely, or run this script in a terminal for a hidden prompt." >&2; exit 1; }
                  read -r -s -p "OpenAI tunnel runtime key (hidden, not saved): " CONTROL_PLANE_API_KEY
                  printf '\\n' >&2
                  [[ -n "$CONTROL_PLANE_API_KEY" ]] || { echo "A runtime key is required." >&2; exit 1; }
                fi
                export CONTROL_PLANE_API_KEY
                if [[ "$1" == doctor ]]; then
                  exec "$client" doctor --profile "$profile" --profile-dir "$profile_dir" --explain
                fi
                exec "$client" run --profile "$profile" --profile-dir "$profile_dir" --mcp.max-concurrent-requests 1
                ;;
              *) echo "Usage: $0 {init tunnel_ID|doctor|run}" >&2; exit 2 ;;
            esac
            """ + "\n"
        for (path, script) in [(launcher, serverScript), (helper, tunnelScript)] {
            try Data(script.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        }
        return helper
    }
}
