import CryptoKit
import Darwin
import Foundation

/// Durable at-most-one execution per request ID, including across tunnel restarts.
/// A crash leaves a reserved receipt: an uncertain send is never repeated automatically.
enum SendLedger {
    static func validateID(_ value: String?) throws {
        guard let value = value, UUID(uuidString: value) != nil else {
            throw ToolError("Dot sends require request_id: a UUID for this exact send. Reuse it on retries; never generate a new ID to retry an uncertain send.")
        }
    }

    private struct Receipt: Codable {
        var fingerprint: String
        var state: String
        var result: String?
        var error: String?
    }

    static func perform(directory: String, requestID: String?, chat: String, text: String,
                        operation: () throws -> ToolContent) throws -> ToolContent {
        try validateID(requestID)
        let id = UUID(uuidString: requestID!)!.uuidString.lowercased()
        let payload = try JSONSerialization.data(withJSONObject: ["chat": chat, "text": text], options: .sortedKeys)
        let fingerprint = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let root = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw ToolError("Cannot open the private send-receipt directory.") }
        defer { close(root) }
        var info = stat()
        guard fstat(root, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
            throw ToolError("The send-receipt directory must belong to this user and have mode 0700.")
        }
        let fd = openat(root, id + ".json", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw ToolError("Cannot open the send receipt; nothing was sent.") }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_mode & 0o077 == 0, info.st_nlink == 1 else {
            throw ToolError("Unsafe send receipt; nothing was sent.")
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw ToolError("This request_id is already in progress. Check read_chat before trying again.")
        }
        defer { flock(fd, LOCK_UN) }
        guard fstat(fd, &info) == 0, info.st_size <= 1_048_576 else {
            throw ToolError("Invalid send receipt. Check read_chat; do not resend automatically.")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let existing = try handle.readToEnd() ?? Data()
        if !existing.isEmpty {
            guard let receipt = try? JSONDecoder().decode(Receipt.self, from: existing),
                  receipt.fingerprint == fingerprint else {
                throw ToolError("request_id was used for a different send or its receipt is damaged. Do not resend automatically.")
            }
            if receipt.state == "finished" {
                if let error = receipt.error { throw ToolError(error) }
                if let result = receipt.result { return Server.text(result) }
            }
            throw ToolError("A send with this request_id was already attempted; its outcome is uncertain. Check read_chat. It will not be resent.")
        }

        func save(_ receipt: Receipt) throws {
            let data = try JSONEncoder().encode(receipt)
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: data)
            try handle.truncate(atOffset: UInt64(data.count))
            guard fsync(fd) == 0 else { throw ToolError("Could not persist the send receipt. Check read_chat before any retry.") }
        }
        // Persist the intent before invoking Messages, including the new directory entry.
        try save(Receipt(fingerprint: fingerprint, state: "reserved"))
        guard fsync(root) == 0 else { throw ToolError("Could not persist the receipt directory; nothing was sent.") }
        do {
            let content = try operation()
            let result = content.compactMap { $0["text"] as? String }.joined(separator: "\n")
            try save(Receipt(fingerprint: fingerprint, state: "finished", result: result))
            return content
        } catch {
            let message = (error as? ToolError)?.message ?? "Send failed or its outcome is uncertain. Check read_chat before any retry."
            // On a write failure the reservation remains, or parsing fails closed.
            try? save(Receipt(fingerprint: fingerprint, state: "finished", error: message))
            throw ToolError(message)
        }
    }
}
