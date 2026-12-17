// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// Send: posts a report to the Worker (SorcRR/macrazer-worker, private), which emails it to the maintainer and
/// keeps nothing. The only network request the device test makes, and only when asked.
enum DeviceReportSender {
    enum Outcome: Equatable {
        case sent
        /// The Worker refused the report itself. Sending it again won't change that.
        case refused
        /// Too many reports from here today, or too many at once.
        case tooMany
        /// No answer: offline, a timeout, or the Worker is down.
        case unavailable
    }

    /// The Worker's statuses: 200 sent, 429 rate limited, any other 4xx refused.
    static func outcome(status: Int) -> Outcome {
        switch status {
        case 200..<300: return .sent
        case 429: return .tooMany
        case 400..<500: return .refused
        default: return .unavailable
        }
    }

    /// The report as the Worker takes it: compact JSON, cut to fit its 16 KB cap, and with
    /// the reply email, which goes to the maintainer alone.
    static func request(_ report: DeviceReport, to endpoint: URL) -> URLRequest {
        let body = DeviceReportOutput.json(DeviceReportOutput.fitted(report), forPublic: false, pretty: false)
        return request(body: Data(body.utf8), to: endpoint)
    }

    /// Longer than the Worker's other answers get: it may be handing the report to a slow mail
    /// server, and giving up early says "wasn't sent" about a report that was.
    static let timeout: TimeInterval = 30

    /// A JSON POST to the Worker. Shared with issue and crash reports, which go the same way.
    static func request(body: Data, to endpoint: URL) -> URLRequest {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("MacRazer/\(AppInfo.displayVersion)", forHTTPHeaderField: "User-Agent")
        request.httpBody = body
        return request
    }

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static func send(_ report: DeviceReport, to endpoint: URL,
                     transport: Transport = { try await WorkerSession.shared.data(for: $0) }) async -> Outcome {
        await post(request(report, to: endpoint), transport: transport)
    }

    static func post(_ request: URLRequest,
                     transport: Transport = { try await WorkerSession.shared.data(for: $0) }) async -> Outcome {
        do {
            let (_, response) = try await transport(request)
            return outcome(status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            return .unavailable
        }
    }
}

/// How the app talks to the Worker, for device reports and usage stats alike.
/// Ephemeral, so nothing leaves cookies or cache behind, and quick to give up, except on a
/// report: someone may be watching a spinner, and a ping that fails is simply due again later.
enum WorkerSession {
    static let shared: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        // Caps every request, whatever it asks for itself, so it can't be under a report's.
        configuration.timeoutIntervalForResource = DeviceReportSender.timeout
        configuration.waitsForConnectivity = false
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()
}
