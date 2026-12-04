import Darwin
import Foundation
import XCTest
@testable import IMessageMCPCore

final class DotTests: Fixture {
    var ledger: String { directory.appendingPathComponent("receipts").path }
    let requestID = "169dfdd6-d105-463b-9496-fd09ce2882a4"
    var sendArgs: [String: Any] { ["chat": "+15551230001", "text": "Dot test", "request_id": requestID] }

    func enableDot() {
        configure(["allow_all_chats": true, "send": "allow"])
        server.sendLedgerPath = ledger
    }

    func testRetryAndRestartDoNotSendTwice() throws {
        enableDot()
        let first = try call("send_message", sendArgs)
        let restarted = Server(environment: server.environment, bridge: bridge)
        restarted.sendLedgerPath = ledger
        restarted.sendWait = 0
        let second = try restarted.call("send_message", sendArgs)
        XCTAssertEqual(second.first?["text"] as? String, first)
        XCTAssertEqual(bridge.sends.count, 1)
        let receipt = try String(contentsOfFile: ledger + "/" + requestID + ".json")
        XCTAssertFalse(receipt.contains("Dot test"))
    }

    func testDifferentPayloadCannotReuseID() throws {
        enableDot()
        _ = try call("send_message", sendArgs)
        var args = sendArgs
        args["text"] = "different"
        XCTAssertThrowsError(try call("send_message", args))
        args = sendArgs; args["chat"] = "chat777"
        XCTAssertThrowsError(try call("send_message", args))
        XCTAssertEqual(bridge.sends.count, 1)
    }

    func testMissingIDAndRevokedAccessBlockSends() throws {
        enableDot()
        var args = sendArgs; args.removeValue(forKey: "request_id")
        XCTAssertThrowsError(try call("send_message", args))
        XCTAssertTrue(bridge.sends.isEmpty)
        _ = try call("send_message", sendArgs)
        configure(["allowed_chats": [], "send": "allow"])
        XCTAssertThrowsError(try call("send_message", sendArgs))
        configure(["allow_all_chats": true, "send": "off"])
        XCTAssertThrowsError(try call("send_message", sendArgs))
        XCTAssertEqual(bridge.sends.count, 1)
    }

    func testUnknownOutcomeNeverFallsBackOrRetries() throws {
        enableDot()
        bridge.sendResults = [(false, "delivery unavailable"), (true, "")]
        XCTAssertThrowsError(try call("send_message", sendArgs))
        XCTAssertThrowsError(try call("send_message", sendArgs))
        XCTAssertEqual(bridge.sends.count, 1)
    }

    func testInterruptedAndCorruptReceiptsFailClosed() throws {
        enableDot()
        _ = try call("send_message", sendArgs)
        let path = ledger + "/" + requestID + ".json"
        var receipt = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! [String: Any]
        receipt["state"] = "reserved"; receipt.removeValue(forKey: "result")
        try JSONSerialization.data(withJSONObject: receipt).write(to: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try call("send_message", sendArgs))
        try Data("broken".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try call("send_message", sendArgs))
        XCTAssertEqual(bridge.sends.count, 1)
    }

    func testReceiptSymlinksAndConcurrentRequestsAreRejected() throws {
        enableDot()
        try FileManager.default.createDirectory(atPath: ledger, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = ledger + "/" + requestID + ".json"
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: configPath)
        XCTAssertThrowsError(try call("send_message", sendArgs))
        try FileManager.default.removeItem(atPath: path)
        let fd = open(path, O_RDWR | O_CREAT, 0o600)
        defer { close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        XCTAssertThrowsError(try call("send_message", sendArgs))
        XCTAssertTrue(bridge.sends.isEmpty)
    }

    func testDeclinedConfirmationIsNotRepeatedOnRetry() throws {
        enableDot()
        configure(["allow_all_chats": true, "send": "confirm"])
        bridge.confirmAnswers = [.dontSend, .send]
        XCTAssertThrowsError(try call("send_message", sendArgs))
        XCTAssertThrowsError(try call("send_message", sendArgs))
        XCTAssertEqual(bridge.confirms.count, 1)
        XCTAssertTrue(bridge.sends.isEmpty)
    }

    func testAllConversationsCanBePaged() throws {
        let first = try call("list_chats", ["limit": 1])
        XCTAssertTrue(first.contains("next_offset: 1"))
        let second = try call("list_chats", ["limit": 1, "offset": 1])
        XCTAssertNotEqual(rows(first), rows(second))
        let last = try call("list_chats", ["limit": 1, "offset": 2])
        XCTAssertTrue(last.contains("End of conversations."))
        XCTAssertTrue(try call("list_chats", ["offset": 999]).contains("No conversations"))
        XCTAssertThrowsError(try call("list_chats", ["offset": -1]))
    }

    func testRPCRejectsMalformedRequestsAndNeverExecutesNotifications() throws {
        enableDot()
        let notification: [String: Any] = ["jsonrpc": "2.0", "method": "tools/call",
            "params": ["name": "send_message", "arguments": sendArgs]]
        XCTAssertNil(server.receive(try JSONSerialization.data(withJSONObject: notification)))
        XCTAssertTrue(bridge.sends.isEmpty)
        for raw in ["{", "[]", "null", "{\"jsonrpc\":\"1.0\",\"id\":1,\"method\":\"ping\"}",
                    "{\"jsonrpc\":\"2.0\",\"id\":true,\"method\":\"ping\"}",
                    "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"send_message\",\"arguments\":[]}}"] {
            XCTAssertNotNil(server.receive(Data(raw.utf8))?["error"])
        }
        XCTAssertNotNil(server.receive(Data(repeating: 32, count: 262_145))?["error"])
    }

    func testDotDiscoveryAndStatusNeedNoMessagesAccess() throws {
        server.environment.chatDB = "/nonexistent/dot-fixture.db"
        enableDot()
        let status = try call("get_status")
        XCTAssertTrue(status.contains("on (Dot)"))
        let result = server.handle(method: "tools/list", params: [:])!
        let specs = result["tools"] as! [[String: Any]]
        let send = specs.first { $0["name"] as? String == "send_message" }!
        XCTAssertTrue(((send["inputSchema"] as! [String: Any])["required"] as! [String]).contains("request_id"))
        XCTAssertEqual(server.handle(method: "initialize", params: ["protocolVersion": "unsupported"])?["protocolVersion"] as? String, "2025-06-18")
    }

    func testDotSetupKeepsOptionsAndQuotesPaths() throws {
        let dir = directory.appendingPathComponent("Dot's setup $HOME `literal`").path
        let executable = "/Applications/O'Brien $HOME `literal`/imessage-mcp"
        let helper = try DotSetup.prepare(executable: executable, directory: dir)
        let config = dir + "/config.json"
        XCTAssertFalse(try Config.load(config).allowAllChats)
        try writeJSON(["allowed_chats": ["chat777"], "send": "confirm"], to: config)
        _ = try DotSetup.prepare(executable: executable, directory: dir)
        XCTAssertEqual(try Config.load(config).allowedChats, ["chat777"])
        XCTAssertEqual(try Config.load(config).send, "confirm")
        let launcher = try String(contentsOfFile: dir + "/server.sh")
        XCTAssertTrue(launcher.contains(DotSetup.quote(executable)))
        XCTAssertTrue(launcher.contains("-u CONTROL_PLANE_API_KEY"))
        XCTAssertTrue(try String(contentsOfFile: helper).contains("--mcp-command"))
    }
}
