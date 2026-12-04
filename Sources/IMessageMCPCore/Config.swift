import Foundation

public let version = "0.1.0"
public let bundleIdentifier = "com.shivgodhia.imessage-mcp"

/// Something the caller did wrong or that the Mac refused. Shown to the client as the tool's error.
public struct ToolError: Error {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// Where the server finds things. Tests point these at throwaway files.
public struct Environment {
    public var chatDB: String
    public var configPath: String
    public var attachmentRoot: String
    public var addressBooks: () -> [String]

    public init(chatDB: String, configPath: String, attachmentRoot: String? = nil, addressBooks: @escaping () -> [String]) {
        self.chatDB = chatDB
        self.configPath = configPath
        self.attachmentRoot = attachmentRoot ?? URL(fileURLWithPath: chatDB).deletingLastPathComponent().appendingPathComponent("Attachments").path
        self.addressBooks = addressBooks
    }

    public static func live() -> Environment {
        let home = NSHomeDirectory()
        let overrides = ProcessInfo.processInfo.environment
        return Environment(
            chatDB: overrides["IMESSAGE_DB"] ?? home + "/Library/Messages/chat.db",
            configPath: overrides["IMESSAGE_MCP_CONFIG"] ?? home + "/.config/imessage-mcp/config.json",
            addressBooks: {
                let root = home + "/Library/Application Support/AddressBook"
                var paths = [root + "/AddressBook-v22.abcddb"]
                let sources = (try? FileManager.default.contentsOfDirectory(atPath: root + "/Sources")) ?? []
                for source in sources.sorted() {
                    paths.append(root + "/Sources/" + source + "/AddressBook-v22.abcddb")
                }
                return paths.filter { FileManager.default.fileExists(atPath: $0) }
            }
        )
    }
}

/// The user's options, from ~/.config/imessage-mcp/config.json. Read on every call.
public struct Config {
    /// Stable conversation identifiers only. Empty grants no access.
    public var allowedChats: [String] = []
    public var allowAllChats = false
    /// "allow": send when asked. The MCP client (for example, ChatGPT) does the asking,
    /// the way it does for connectors like Gmail.
    /// "confirm": also show a dialog on the Mac with the recipient and exact text,
    /// and send only on a click.
    /// "off": never send.
    public var send = "off"
    /// With "confirm": conversations that skip the dialog. Its Always Allow button adds one.
    public var alwaysAllowSend: [String] = []

    static func strings(_ value: Any?, key: String) throws -> [String] {
        guard let value = value else { return [] }
        guard let list = value as? [String],
              list.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw ToolError("\(key) must be an array of non-empty conversation identifiers.")
        }
        return list
    }

    public static func load(_ path: String) throws -> Config {
        var config = Config()
        guard FileManager.default.fileExists(atPath: path) else { return config }
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw ToolError("Could not read config \(path): it is not valid JSON.")
        }
        let known: Set<String> = ["allowed_chats", "allow_all_chats", "always_allow_send", "send"]
        guard Set(json.keys).isSubset(of: known) else {
            throw ToolError("Unknown configuration key. Check allowed_chats, allow_all_chats, always_allow_send and send.")
        }
        config.allowedChats = try strings(json["allowed_chats"], key: "allowed_chats")
        config.alwaysAllowSend = try strings(json["always_allow_send"], key: "always_allow_send")
        if let value = json["allow_all_chats"] {
            guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
                throw ToolError("allow_all_chats must be true or false.")
            }
            config.allowAllChats = flag.boolValue
        }
        guard !config.allowAllChats || config.allowedChats.isEmpty else {
            throw ToolError("Use either allow_all_chats or a non-empty allowed_chats list, not both.")
        }
        if let value = json["send"] {
            guard let send = value as? String, ["off", "confirm", "allow"].contains(send) else {
                throw ToolError("send must be exactly off, confirm or allow.")
            }
            config.send = send
        }
        return config
    }

    /// Adds a conversation to always_allow_send, keeping the rest of the file.
    public static func rememberAlwaysAllow(_ entry: String, path: String) throws {
        let config = try load(path)
        guard config.send == "confirm" else {
            throw ToolError("Sending settings changed. Review them before sending again.")
        }
        var json: [String: Any] = ["allowed_chats": config.allowedChats,
                                  "allow_all_chats": config.allowAllChats,
                                  "send": config.send]
        var entries = config.alwaysAllowSend
        if !entries.contains(entry) { entries.append(entry) }
        json["always_allow_send"] = entries
        try writeJSON(json, to: path)
    }

    public static func createDefaultIfMissing(_ path: String) throws {
        guard !FileManager.default.fileExists(atPath: path) else { return }
        let json: [String: Any] = ["allowed_chats": [String](), "allow_all_chats": false, "send": "off", "always_allow_send": [String]()]
        try writeJSON(json, to: path)
    }
}

func writeJSON(_ json: [String: Any], to path: String, mode: Int = 0o600) throws {
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
}
