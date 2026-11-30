import Foundation
import FoundationModels
import ThymeCore

/// Writes the family's summaries of apps and websites (`AppSummary`, PLAN.md §4.5) with Apple Intelligence's on-phone
/// model, from the App Store's listing or the site's home page. Parents' phones only; one of them writes the backlog
/// (`AppSummaries.isWriter`), and the family shares what it writes.
@MainActor
final class AppSummarizer {
    static let shared = AppSummarizer()

    /// Whether this phone can write summaries: Apple Intelligence is on and its model is ready.
    static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    /// Being written now (the details screen and the backlog can ask for the same one).
    private var working: Set<UUID> = []
    /// Put off until the next launch: a site that didn't answer, or the model failed on this one.
    private var putOff: Set<UUID> = []

    enum Outcome: Sendable {
        /// To save: its text nil when there was nothing to go on or the model wouldn't write one.
        case written(AppSummary)
        /// Not now: put off until the next launch, or already being written.
        case skipped
        /// The phone is offline, or the model can't run now: nothing else can be written either, so the backlog stops
        /// (until the next launch, or the next time it's asked) without putting anything off.
        case stopped
    }

    func summarize(_ target: AppSummaries.Target) async -> Outcome {
        guard Self.isAvailable else { return .stopped }
        guard !working.contains(target.id), !putOff.contains(target.id) else { return .skipped }
        working.insert(target.id)
        defer { working.remove(target.id) }
        let outcome = await Self.write(target)
        if case .skipped = outcome { putOff.insert(target.id) }
        return outcome
    }

    private enum Fetched: Sendable {
        case source(AppSummaries.Source)
        /// Looked, and there's nothing to summarize: not in the App Store, an error or bot-check page.
        case nothing
        /// This one didn't answer, or too slowly: try it another time.
        case failed
        /// The phone is offline.
        case offline
    }

    private nonisolated static func write(_ target: AppSummaries.Target) async -> Outcome {
        let origin: AppSummary.Origin = target.kind == .app ? .appStore : .website
        let fetched = target.kind == .app ? await appStore(target.identifier) : await website(target.identifier)
        let source: AppSummaries.Source
        switch fetched {
        case let .source(found): source = found
        case .nothing: return .written(AppSummary(kind: target.kind, identifier: target.identifier, text: nil, origin: origin))
        case .failed: return .skipped
        case .offline: return .stopped
        }
        // Summarizing a page's own words: the permissive guardrails, so a news site's headlines don't stop it.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        for limit in [3_000, 1_200] {
            let session = LanguageModelSession(model: model, instructions: AppSummaries.instructions)
            do {
                let response = try await session.respond(to: AppSummaries.prompt(for: target, source: source, limit: limit),
                                                         options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 160))
                return .written(AppSummary(kind: target.kind, identifier: target.identifier,
                                           text: AppSummaries.cleaned(response.content), origin: origin))
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .exceededContextWindowSize: continue
                // It won't write about this one: no phone asks again.
                case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale:
                    return .written(AppSummary(kind: target.kind, identifier: target.identifier, text: nil, origin: origin))
                // The model can't run now, for any of them.
                case .assetsUnavailable, .rateLimited: return .stopped
                default: return .skipped
                }
            } catch {
                return .skipped
            }
        }
        return .written(AppSummary(kind: target.kind, identifier: target.identifier, text: nil, origin: origin))
    }

    /// The most of a home page read: its title and description are near the top.
    private nonisolated static let pageLimit = 600_000

    private nonisolated static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        // The whole fetch, not just the gaps between packets: a page that never stops sending ends here.
        configuration.timeoutIntervalForResource = 20
        configuration.httpAdditionalHeaders = ["Accept-Language": "en"]
        return URLSession(configuration: configuration)
    }

    /// The App Store's listing, from its public lookup (as `AppCatalog` names apps).
    private nonisolated static func appStore(_ bundle: String) async -> Fetched {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [URLQueryItem(name: "bundleId", value: bundle)]
        let session = session()
        defer { session.finishTasksAndInvalidate() }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(from: components.url!)
        } catch let error as URLError where offline.contains(error.code) {
            return .offline
        } catch {
            return .failed
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return .failed }
        return AppSummaries.appStore(lookup: data).map(Fetched.source) ?? .nothing
    }

    /// The site's home page, for the domain and then its parent's (`SiteIcons.hosts`). A host that doesn't exist or
    /// won't connect counts as having nothing (many of Apple's domains are ad and tracking hosts with no page); a page
    /// too slow to load, or one that drops the connection, waits for another launch, and being offline stops the backlog.
    private nonisolated static func website(_ domain: String) async -> Fetched {
        let session = session()
        defer { session.finishTasksAndInvalidate() }
        var failed = false
        for host in SiteIcons.hosts(for: domain) {
            guard let home = URL(string: "https://\(host)/") else { continue }
            // Streamed, so the answer's type is checked before its body and reading stops at `pageLimit`.
            var data = Data()
            do {
                let (bytes, response) = try await session.bytes(from: home)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      (http.mimeType ?? "text/html").contains("html") else {
                    bytes.task.cancel()
                    continue
                }
                data.reserveCapacity(min(Int(max(http.expectedContentLength, 0)), pageLimit))
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= pageLimit { break }
                }
                bytes.task.cancel()
            } catch let error as URLError where offline.contains(error.code) {
                return .offline
            } catch let error as URLError where error.code == .timedOut || error.code == .networkConnectionLost {
                // Too slow, or the connection dropped (a host that resets it does this too, so it isn't "offline"):
                // only this one waits for another launch.
                failed = true
                continue
            } catch {
                continue
            }
            let source = AppSummaries.website(html: String(decoding: data, as: UTF8.self))
            if !source.isEmpty { return .source(source) }
        }
        return failed ? .failed : .nothing
    }

    /// Errors only the phone's own connection causes. Not `.networkConnectionLost`: one host resetting its
    /// connections causes that too, and stopping on it would stop the backlog at that host on every pass.
    private nonisolated static let offline: Set<URLError.Code> = [.notConnectedToInternet, .dataNotAllowed,
                                                                  .internationalRoamingOff, .callIsActive]
}
