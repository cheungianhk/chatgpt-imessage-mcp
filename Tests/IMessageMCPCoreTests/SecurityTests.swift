import AppKit
import Foundation
import XCTest

@testable import IMessageMCPCore

final class SecurityTests: Fixture {
    let sendArgs: [String: Any] = ["chat": "+15551230001", "text": "synthetic message"]

    func rawConfig(_ options: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: options).write(to: URL(fileURLWithPath: configPath))
    }

    func testMalformedConfigFailsClosed() throws {
        let bad: [[String: Any]] = [
            ["send": "OFF"], ["send": false], ["send": NSNull()], ["send": "confrim"],
            ["allowed_chats": "landlord@example.com"], ["allowed_chats": [1]],
            ["allowed_chats": [" "]], ["allowed_chats": NSNull()],
            ["always_allow_send": "chat777"], ["always_allow_send": [false]],
            ["allow_all_chats": 1], ["allow_all_chats": "true"],
            ["allow_all_chats": true, "allowed_chats": ["chat777"]],
            ["allowed_chat": ["chat777"]],
        ]
        for config in bad {
            try rawConfig(config)
            XCTAssertThrowsError(try Config.load(configPath))
            XCTAssertThrowsError(try call("list_chats"))
            XCTAssertThrowsError(try call("send_message", sendArgs))
        }
        XCTAssertTrue(bridge.sends.isEmpty)
    }

    func testEmptyAndMissingAccessListsDenyAllChats() throws {
        for config: [String: Any] in [[:], ["allowed_chats": []], ["send": "allow"]] {
            try rawConfig(config)
            XCTAssertTrue(rows(try call("list_chats")).isEmpty)
            XCTAssertThrowsError(try call("read_chat", ["chat": "chat777"]))
            XCTAssertThrowsError(try call("send_message", sendArgs))
        }
        XCTAssertTrue(bridge.sends.isEmpty)
    }

    func testMalformedConfigIsNotReplacedByRememberAlwaysAllow() throws {
        try Data("{broken".utf8).write(to: URL(fileURLWithPath: configPath))
        XCTAssertThrowsError(try Config.rememberAlwaysAllow("chat777", path: configPath))
        XCTAssertEqual(try String(contentsOfFile: configPath), "{broken")
    }

    func testGroupCannotInheritPhonePermissionsByRenaming() throws {
        configure(["allowed_chats": ["+15551230001"], "send": "confirm", "always_allow_send": ["+15551230001"]])
        execute("update chat set display_name = '+15551230001' where ROWID = 3")
        XCTAssertThrowsError(try call("read_chat", ["chat": "chat777"]))
        XCTAssertThrowsError(try call("send_message", ["chat": "chat777", "text": "test"]))
        configure(["allow_all_chats": true, "send": "confirm", "always_allow_send": ["+15551230001"]])
        XCTAssertThrowsError(try call("send_message", ["chat": "chat777", "text": "test"]))
        XCTAssertEqual(bridge.confirms.count, 1)
        XCTAssertTrue(bridge.sends.isEmpty)
    }

    func testGroupNamesDoNotGrantAccess() throws {
        configure(["allowed_chats": ["Flat hunt"], "send": "off"])
        XCTAssertThrowsError(try call("read_chat", ["chat": "chat777"]))
        configure(["allowed_chats": ["chat777"], "send": "off"])
        XCTAssertTrue(try call("read_chat", ["chat": "Flat hunt"]).contains("xxx"))
    }

    func testPhoneReferenceNeverFallsBackToGroupName() throws {
        execute("update chat set display_name = '+15559990000' where ROWID = 3")
        configure(["send": "allow", "allow_all_chats": true])
        try call("send_message", ["chat": "+15559990000", "text": "test"])
        XCTAssertEqual(bridge.sends.first?.target, "+15559990000")
        XCTAssertEqual(bridge.sends.first?.mode, "imessage")
        execute("update chat set display_name = '5559990000' where ROWID = 3")
        XCTAssertThrowsError(try call("send_message", ["chat": "5559990000", "text": "test"]))
        XCTAssertEqual(bridge.sends.count, 1)
    }

    func testInternationalNumbersDoNotSharePermissions() throws {
        execute("insert into chat values (9, 'iMessage;-;+445551230001', 45, '+445551230001', null)")
        insertMessage(9, text: "different country", blob: nil, minutesAgo: 0, mine: false, handle: 0, chat: 9, read: false)
        configure(["allowed_chats": ["+15551230001"], "send": "confirm", "always_allow_send": ["+15551230001"]])
        XCTAssertThrowsError(try call("read_chat", ["chat": "+445551230001"]))
        XCTAssertThrowsError(try call("send_message", ["chat": "+445551230001", "text": "test"]))
        configure(["send": "confirm", "always_allow_send": ["+15551230001"]])
        XCTAssertThrowsError(try call("send_message", ["chat": "+445551230001", "text": "test"]))
        XCTAssertEqual(bridge.confirms.count, 1)
        XCTAssertTrue(bridge.sends.isEmpty)
        XCTAssertNotEqual(norm("+15551230001"), norm("5551230001"))
    }

    func testMalformedNumbersReturnErrorsInsteadOfCrashing() throws {
        let bad: [Any] = ["nan", "inf", "1", NSNull(), true, Double.nan, Double.infinity, 1e100, -1, 1.5]
        for value in bad {
            XCTAssertThrowsError(try call("list_chats", ["limit": value]))
            XCTAssertThrowsError(try call("read_chat", ["chat": "chat777", "before_id": value]))
            XCTAssertThrowsError(try call("read_chat", ["chat": "chat777", "after_id": value]))
            XCTAssertThrowsError(try call("new_messages", ["after_id": value]))
            XCTAssertThrowsError(try call("get_attachment", ["attachment_id": value]))
        }
        for value: Any in ["nan", true, Double.infinity, -1.0, 1e100] {
            XCTAssertThrowsError(try call("search_messages", ["query": "rent", "since_days": value]))
            XCTAssertThrowsError(try call("new_messages", ["since_minutes": value]))
        }
        XCTAssertEqual(try Server.limit(["limit": 1_000_000], default: 20, max: 200), 200)
        XCTAssertEqual(try Server.limit([:], default: 20, max: 200), 20)
    }

    func testOversizedAndNulMessagesAreRejected() throws {
        configure(["send": "allow"])
        for text in [String(repeating: "a", count: 65_537), "prefix\0hidden"] {
            XCTAssertThrowsError(try call("send_message", ["chat": "+15551230001", "text": text]))
        }
        XCTAssertTrue(bridge.sends.isEmpty)
    }

    func testConfirmationIncludesFullMessageAndRecipient() {
        let text = String(repeating: "x", count: 5000) + "SENSITIVE SUFFIX"
        let scroll = LiveBridge.confirmationView(text: text, recipient: "chat777 (+15551230001)")
        let view = scroll.documentView as! NSTextView
        XCTAssertEqual(view.string, "To: chat777 (+15551230001)\n\n" + text)
        XCTAssertTrue(scroll.hasVerticalScroller)
        XCTAssertFalse(view.isEditable)
        view.layoutManager!.ensureLayout(for: view.textContainer!)
        XCTAssertTrue(view.frame.height > scroll.contentSize.height)
    }

    func testAttachmentConfinementAndNormalImage() throws {
        let root = directory.appendingPathComponent("Attachments")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let outside = directory.appendingPathComponent("private.png")
        let image = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l9sAAAAASUVORK5CYII=")!
        try image.write(to: outside)
        let inside = root.appendingPathComponent("photo.png")
        try image.write(to: inside)
        let link = root.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let dirLink = root.appendingPathComponent("linked-directory")
        try FileManager.default.createSymbolicLink(at: dirLink, withDestinationURL: directory)
        for path in [outside.path, link.path, dirLink.appendingPathComponent("private.png").path,
                     root.path + "/../private.png", root.path + "-other/private.png", root.path] {
            XCTAssertThrowsError(try readAttachment(at: path, root: root.path, loadContents: true))
        }
        XCTAssertEqual(try readAttachment(at: inside.path, root: root.path, loadContents: true), image)
        XCTAssertNil(try readAttachment(at: root.appendingPathComponent("missing").path, root: root.path, loadContents: true))
        execute("insert into attachment values (7, '\(inside.path)', 'photo.png', 'image/png', 1)")
        execute("insert into message_attachment_join values (5, 7)")
        let result = try server.call("get_attachment", ["attachment_id": 7])
        XCTAssertTrue(result.contains { $0["type"] as? String == "image" })
        configure(["allowed_chats": ["chat777"]])
        XCTAssertThrowsError(try server.call("get_attachment", ["attachment_id": 7]))
    }

    func testAttachmentRejectsSymlinkRootAndOversizedFiles() throws {
        let root = directory.appendingPathComponent("Attachments")
        let elsewhere = directory.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data([0]).write(to: elsewhere.appendingPathComponent("file"))
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: elsewhere)
        XCTAssertThrowsError(try readAttachment(at: root.path + "/file", root: root.path, loadContents: true))
        try FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let large = root.appendingPathComponent("large")
        try Data().write(to: large)
        let file = try FileHandle(forWritingTo: large)
        try file.truncate(atOffset: 21 * 1024 * 1024)
        try file.close()
        XCTAssertThrowsError(try readAttachment(at: large.path, root: root.path, loadContents: true))
        XCTAssertThrowsError(try readAttachment(at: root.path + "/.", root: root.path, loadContents: true))
    }
}
