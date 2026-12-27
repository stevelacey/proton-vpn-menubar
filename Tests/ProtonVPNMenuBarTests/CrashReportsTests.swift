import Foundation
import Sentry
import Testing
@testable import ProtonVPNMenuBar

@Suite struct CrashReportsOptOutTests {
    private func enabled(_ settings: String?) throws -> Bool {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try settings?.write(to: directory.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        return CrashReports.enabled(settingsDirectory: directory.path)
    }

    @Test func offOnlyWhenTurnedOffInProtonsSettings() throws {
        #expect(try !enabled(#"{"anonymous_crash_reports": false, "ipv6": true}"#))
        #expect(try enabled(#"{"anonymous_crash_reports": true}"#))
        // Proton's default is on: before the setting's been saved, or before there's a file at all.
        #expect(try enabled(#"{"ipv6": true}"#))
        #expect(try enabled("not json"))
        #expect(try enabled(nil))
    }
}

@Suite struct CrashReportsScrubbingTests {
    @Test func hidesUsernamesInPaths() {
        #expect(CrashReports.scrub("/Users/jane/Applications/Proton VPN Menu Bar.app/Contents/MacOS/x")
            == "/Users/<HIDDEN>/Applications/Proton VPN Menu Bar.app/Contents/MacOS/x")
        #expect(CrashReports.scrub("Couldn't open '/Users/jane' or /Users/Jane Doe/.config")
            == "Couldn't open '/Users/<HIDDEN>' or /Users/<HIDDEN>/.config")
        #expect(CrashReports.scrub("file:///Users/jane/a") == "file:///Users/<HIDDEN>/a")
        #expect(CrashReports.scrub("/Users/Shared/a /opt/homebrew/bin/protonvpn") == "/Users/Shared/a /opt/homebrew/bin/protonvpn")
    }

    @Test func scrubsEverywhereInAnEvent() throws {
        let path = "/Users/jane/x"
        let event = Event()
        event.user = User(userId: "device")
        event.serverName = "Janes-MacBook"
        event.message = SentryMessage(formatted: path)
        let exception = Exception(value: path, type: "Error")
        let frame = Frame()
        frame.fileName = path
        frame.package = path
        frame.function = path
        exception.stacktrace = SentryStacktrace(frames: [frame], registers: [:])
        let mechanism = Mechanism(type: "NSError")
        mechanism.desc = path
        mechanism.data = ["path": path]
        exception.mechanism = mechanism
        event.exceptions = [exception]
        let image = DebugMeta()
        image.codeFile = path
        event.debugMeta = [image]
        let breadcrumb = Breadcrumb()
        breadcrumb.message = path
        breadcrumb.setData(value: [path], key: "paths")
        event.breadcrumbs = [breadcrumb]
        event.context = ["app": ["app_path": path, "device_app_hash": "abc", "nested": ["p": path]], "culture": ["timezone": "America/Sao_Paulo"]]
        event.extra = ["path": path]
        event.tags = ["path": path]

        let scrubbed = CrashReports.scrub(event)
        #expect(scrubbed.user?.userId == nil && scrubbed.user?.ipAddress == "0.0.0.0" && scrubbed.serverName == nil)
        #expect(scrubbed.context?["app"]?["device_app_hash"] == nil && scrubbed.context?["culture"] == nil)
        let serialized = String(decoding: try JSONSerialization.data(withJSONObject: scrubbed.serialize(), options: .withoutEscapingSlashes), as: UTF8.self)
        #expect(!serialized.contains("jane"))
        #expect(serialized.contains("/Users/<HIDDEN>/x"))
    }
}
