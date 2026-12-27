// Anonymous crash and error reports, sent to Sentry unless Proton's setting for them is off.
import Foundation
import Sentry

/// Something wrong with the `protonvpn` command, worth a report. None of these carry its output,
/// which can name the account or your IP address.
enum CLIProblem: Error, Equatable, CustomNSError, CustomStringConvertible {
    case notFound
    case couldNotRun(command: String)
    case crashed(command: String, status: Int32)
    case failed(command: String, status: Int32)
    case unreadable(command: String, reason: String)

    static let errorDomain = "CLIProblem"

    var errorCode: Int {
        switch self {
        case .notFound: 1
        case .couldNotRun: 2
        case .crashed: 3
        case .failed: 4
        case .unreadable: 5
        }
    }

    var errorUserInfo: [String: Any] { [NSDebugDescriptionErrorKey: description] }

    var description: String {
        switch self {
        case .notFound: "protonvpn wasn't found"
        case .couldNotRun(let command): "Couldn't run protonvpn \(command)"
        case .crashed(let command, let status): "protonvpn \(command) crashed with status \(status)"
        case .failed(let command, let status): "protonvpn \(command) exited with status \(status)"
        case .unreadable(let command, let reason): "Couldn't read protonvpn \(command): \(reason)"
        }
    }

    /// The subcommand, without what it was given, such as a server or a city.
    static func name(_ arguments: [String]) -> String {
        let known = ["status", "settings", "account", "list", "servers", "set", "dns", "off", "setup",
                     "signin", "signout", "city", "fastest", "random", "sc", "tor", "p2p"]
        guard let first = arguments.first, known.contains(first) else { return "connect" }
        return first
    }

    /// What's wrong with JSON that wouldn't decode: the kind of error and the field, never the value.
    static func reason(_ error: Error) -> String {
        let (kind, context): (String, DecodingError.Context?) = switch error as? DecodingError {
        case .typeMismatch(_, let context): ("wrong type", context)
        case .valueNotFound(_, let context): ("missing value", context)
        case .keyNotFound(let key, let context): ("missing key \(key.stringValue)", context)
        case .dataCorrupted(let context): ("not JSON", context)
        default: ("unknown error", nil)
        }
        let path = (context?.codingPath ?? []).map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        return path.isEmpty ? kind : "\(kind) at \(path)"
    }
}

enum CrashReports {
    static let dsn = "https://cf655905d385178ce85ddaac1d9aa542@o70065.ingest.us.sentry.io/4512673825751040"

    /// Proton's anonymous crash reports setting, from the settings file its CLI writes; on unless it's
    /// been turned off.
    static func enabled(settingsDirectory: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: settingsDirectory + "/settings.json"),
              let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
        return settings["anonymous_crash_reports"] as? Bool ?? true
    }

    static func start(settingsDirectory: String, version: String) {
        guard enabled(settingsDirectory: settingsDirectory) else { return }
        SentrySDK.start { options in
            options.dsn = dsn
            options.releaseName = "proton-vpn-menubar@\(version)"
            options.sendDefaultPii = false
            options.enableCrashHandler = true
            options.enableUncaughtNSExceptionReporting = true
            options.enableAppHangTracking = true
            // Only crashes, hangs and errors: no sessions, requests or clicks.
            options.enableAutoSessionTracking = false
            options.enableAutoPerformanceTracing = false
            options.enableNetworkTracking = false
            options.enableNetworkBreadcrumbs = false
            options.enableAutoBreadcrumbTracking = false
            options.enableCaptureFailedRequests = false
            options.enableSwizzling = false
            options.beforeSend = { event in
                // It may have been turned off since the app opened.
                guard enabled(settingsDirectory: settingsDirectory) else { return nil }
                return scrub(event)
            }
        }
    }

    static func capture(_ error: Error) {
        SentrySDK.capture(error: error) { scope in
            // One issue per problem, not one for every command that fails the same way.
            if let problem = error as? CLIProblem { scope.setFingerprint([problem.description]) }
        }
    }

    /// Hides the username in paths under /Users, e.g. where the app is installed.
    static func scrub(_ text: String) -> String {
        text.replacingOccurrences(of: #"/Users/(?!Shared/)[^/"'\n]+"#, with: "/Users/<HIDDEN>", options: .regularExpression)
    }

    /// The same for anything nested in an event's dictionaries and arrays.
    static func scrub(_ value: Any) -> Any {
        switch value {
        case let text as String: scrub(text)
        case let dictionary as [String: Any]: dictionary.mapValues { scrub($0) }
        case let array as [Any]: array.map { scrub($0) }
        default: value
        }
    }

    /// Takes out anything that says who you are: the user and device ids, and usernames in paths.
    static func scrub(_ event: Event) -> Event {
        // Without an address here, Sentry looks up a city from the one the report was sent from.
        let nobody = User()
        nobody.ipAddress = "0.0.0.0"
        event.user = nobody
        event.serverName = nil
        event.message = event.message.map { SentryMessage(formatted: scrub($0.formatted)) }
        for exception in event.exceptions ?? [] {
            exception.value = exception.value.map { scrub($0) }
            exception.mechanism?.desc = exception.mechanism?.desc.map { scrub($0) }
            exception.mechanism?.data = exception.mechanism?.data?.mapValues { scrub($0) }
        }
        let stacktraces = [event.stacktrace] + (event.exceptions ?? []).map(\.stacktrace) + (event.threads ?? []).map(\.stacktrace)
        for frame in stacktraces.compactMap({ $0 }).flatMap(\.frames) {
            frame.fileName = frame.fileName.map { scrub($0) }
            frame.package = frame.package.map { scrub($0) }
            frame.function = frame.function.map { scrub($0) }
        }
        for image in event.debugMeta ?? [] {
            image.codeFile = image.codeFile.map { scrub($0) }
        }
        for breadcrumb in event.breadcrumbs ?? [] {
            breadcrumb.message = breadcrumb.message.map { scrub($0) }
            for (key, value) in breadcrumb.data ?? [:] {
                breadcrumb.setData(value: scrub(value), key: key)
            }
        }
        // The culture context has your timezone, which says roughly where you are.
        event.context = event.context?.filter { $0.key != "culture" }.mapValues { context in
            context.filter { $0.key != "device_app_hash" }.mapValues { scrub($0) }
        }
        event.extra = event.extra?.mapValues { scrub($0) }
        event.tags = event.tags?.mapValues { scrub($0) }
        return event
    }
}
