import Darwin
import Foundation
import IMessageMCPCore

let usage = """
    iMessage MCP \(version): connects AI clients to Messages on this Mac.

    Usage:
      imessage-mcp                 serve MCP over stdin/stdout
      imessage-mcp serve --dot     serve with durable send receipts (for Secure MCP Tunnel)
      imessage-mcp setup           prepare private Dot tunnel launchers and options
      imessage-mcp setup --client dot|claude [--no-open]
      imessage-mcp serve --dot --config /absolute/path/config.json
      imessage-mcp check           show options and whether the Messages database can be read
      imessage-mcp call <tool> '<json arguments>'
      imessage-mcp call send_message '<json>' --yes   send without the "Send? [y/N]" question
      imessage-mcp uninstall       disconnect from the Claude app
      imessage-mcp version

    Tools: get_status, list_chats, read_chat, search_messages, new_messages, send_message, get_attachment
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("error: " + message + "\n").utf8))
    exit(1)
}

/// True when something is feeding us requests, which is how an MCP client starts a server.
func stdinIsPipe() -> Bool {
    var info = stat()
    guard fstat(STDIN_FILENO, &info) == 0 else { return false }
    let kind = info.st_mode & S_IFMT
    return kind == S_IFIFO || kind == S_IFSOCK
}

let bridge = LiveBridge()
// Shortens how long the optional confirmation dialog (send: "confirm") waits. It can only make "not sent" happen sooner.
if let seconds = ProcessInfo.processInfo.environment["IMESSAGE_MCP_CONFIRM_TIMEOUT"].flatMap(Double.init), seconds > 0 {
    bridge.confirmTimeout = min(seconds, bridge.confirmTimeout)
}
let server = Server(environment: .live(), bridge: bridge)
var arguments = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }
let command = arguments.isEmpty ? nil : arguments.removeFirst()

switch command {
case nil:
    if stdinIsPipe() {
        LiveBridge.runOffMainThread { server.serve() }
    } else if isatty(STDIN_FILENO) != 0 {
        print(usage)
    } else {
        Setup.runInteractive(server: server)  // double-clicked in Finder
    }

case "serve":
    let dot = arguments.contains("--dot")
    arguments.removeAll { $0 == "--dot" }
    if arguments.first == "--config", arguments.count == 2, arguments[1].hasPrefix("/") {
        server.environment.configPath = arguments[1]
        arguments.removeAll()
    } else if dot {
        server.environment.configPath = DotSetup.directory + "/config.json"
    }
    guard arguments.isEmpty else { fail("usage: serve [--dot] [--config /absolute/path/config.json]") }
    if dot {
        server.sendLedgerPath = URL(fileURLWithPath: server.environment.configPath).deletingLastPathComponent().appendingPathComponent("send-receipts").path
        // Leave room within the hosted tunnel's deadline for Messages and delivery checks.
        bridge.confirmTimeout = min(bridge.confirmTimeout, 30)
    }
    LiveBridge.runOffMainThread { server.serve() }

case "setup":
    do {
        let noOpen = arguments.contains("--no-open")
        arguments.removeAll { $0 == "--no-open" }
        var client = "dot"
        var dotDirectory = DotSetup.directory
        var seen = Set<String>()
        while arguments.count >= 2 {
            let option = arguments.removeFirst()
            let value = arguments.removeFirst()
            guard seen.insert(option).inserted else { fail("Duplicate setup option: \(option)") }
            switch option {
            case "--client": client = value
            case "--directory": dotDirectory = value
            default: fail("Unknown setup option: \(option)")
            }
        }
        guard arguments.isEmpty, ["dot", "claude"].contains(client), client == "dot" || !seen.contains("--directory") else {
            fail("usage: setup [--client dot|claude] [--directory /absolute/dot/directory] [--no-open]")
        }
        let executable = Setup.executablePath()
        if client == "dot" {
            let helper = try DotSetup.prepare(executable: executable, directory: dotDirectory)
            print("Dot setup prepared. No cloud connection has been made.")
            print("Options: \(dotDirectory)/config.json")
            print("Tunnel helper: \(helper)")
            print("1. Configure permitted chats and sending. Defaults grant no access and disable sending.")
            print("2. Install OpenAI tunnel-client; create a private tunnel associated with your ChatGPT workspace.")
            print("3. Run the helper with: init tunnel_ID, then doctor, then run.")
            print("4. ChatGPT Plugins > Add custom MCP server > Tunnel: select that tunnel and install your private plugin for Dot.")
            print("Full Disk Access is required for iMessage MCP; Automation permission is required to send.")
            print("Retrieved messages are processed by OpenAI. Keep this Mac awake while the tunnel is running.")
        } else {
            let changed = try Setup.register(executable: executable)
            try Config.createDefaultIfMissing(server.environment.configPath)
            print("Claude: \(changed ? "registered" : "already registered"). Quit Claude completely and reopen it.")
            print("Options: \(server.environment.configPath). Configure permitted chats and sending before use.")
            if !noOpen {
                let open = Process()
                open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                open.arguments = [Setup.fullDiskAccessURL]
                try? open.run()
            }
        }
    } catch {
        fail((error as? ToolError)?.message ?? error.localizedDescription)
    }

case "uninstall":
    do {
        let removed = try Setup.unregister()
        print(removed ? "Disconnected from the Claude app." : "The Claude app was not using iMessage MCP.")
        print("Your options in \(server.environment.configPath) were kept.")
        print("Quit Claude to apply this. Dot connections are separate: stop the tunnel to disconnect Dot.")
    } catch {
        fail((error as? ToolError)?.message ?? error.localizedDescription)
    }

case "check":
    let path = server.environment.configPath
    do {
        let config = try Config.load(path)
        let found = FileManager.default.fileExists(atPath: path) ? "found" : "defaults"
        print("iMessage MCP \(version)")
        print("config: \(path) (\(found))")
        print("  allowed_chats: \(config.allowAllChats ? "all conversations (explicitly enabled)" : (config.allowedChats.isEmpty ? "none" : config.allowedChats.joined(separator: ", ")))")
        print("  send: \(config.send)")
        print("  always_allow_send: \(config.alwaysAllowSend.isEmpty ? "nobody" : config.alwaysAllowSend.joined(separator: ", "))")
        let counts = try server.messageCount()
        print("messages database: ok, \(counts.messages) messages, \(counts.conversations) conversations")
        print("contacts: \(server.contactCount()) numbers and emails with names")
    } catch let error as ToolError {
        print("messages database: FAILED\n  \(error.message)")
        exit(1)
    } catch {
        fail(error.localizedDescription)
    }

case "call":
    let yes = arguments.contains("--yes") || arguments.contains("-y")
    arguments.removeAll { $0 == "--yes" || $0 == "-y" }
    guard let tool = arguments.first else { fail("usage: imessage-mcp call <tool> '<json arguments>'") }
    var toolArguments: [String: Any] = [:]
    if arguments.count > 1 {
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(arguments[1].utf8)) as? [String: Any] else {
            fail("arguments must be a JSON object, like '{\"limit\": 5}'")
        }
        toolArguments = parsed
    }
    // Nobody has approved a send typed into a shell, so ask right here.
    let interactive = isatty(STDIN_FILENO) != 0
    if tool == "send_message" && !yes && !interactive {
        fail("Not sent: there is no terminal to ask in. Add --yes to send without asking.")
    }
    do {
        let content = try server.call(tool, toolArguments) { text, recipient in
            if yes { return true }
            print("To: \(recipient)\n\n\(text)\n\nSend? [y/N] ", terminator: "")
            let answer = (readLine() ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            return answer == "y" || answer == "yes"
        }
        for item in content {
            if let text = item["text"] as? String {
                print(text)
            } else if let data = item["data"] as? String {
                print("<image, \(data.count) base64 characters>")
            }
        }
    } catch let error as ToolError {
        fail(error.message)
    } catch {
        fail("\(error)")
    }

case "version", "--version", "-v":
    print(version)

default:
    print(usage)
}
