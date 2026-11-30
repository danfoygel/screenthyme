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
    /// Put off until the next launch: offline, a site that didn't answer, or the model busy.
    private var putOff: Set<UUID> = []

    /// The summary to save for `target`, its text nil when there was nothing to go on or the model wouldn't write
    /// one. Nil when it's put off until the next launch, or already being written.
    func summarize(_ target: AppSummaries.Target) async -> AppSummary? {
        guard Self.isAvailable, !working.contains(target.id), !putOff.contains(target.id) else { return nil }
        working.insert(target.id)
        defer { working.remove(target.id) }
        guard let summary = await Self.write(target) else {
            putOff.insert(target.id)
            return nil
        }
        return summary
    }

    private enum Fetched: Sendable {
        case source(AppSummaries.Source)
        /// Looked, and there's nothing to summarize: not in the App Store, an error or bot-check page.
        case nothing
        /// Offline, or no answer: try another time.
        case failed
    }

    private nonisolated static func write(_ target: AppSummaries.Target) async -> AppSummary? {
        let origin: AppSummary.Origin = target.kind == .app ? .appStore : .website
        let fetched = target.kind == .app ? await appStore(target.identifier) : await website(target.identifier)
        let source: AppSummaries.Source
        switch fetched {
        case let .source(found): source = found
        case .nothing: return AppSummary(kind: target.kind, identifier: target.identifier, text: nil, origin: origin)
        case .failed: return nil
        }
        // Summarizing a page's own words: the permissive guardrails, so a news site's headlines don't stop it.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        for limit in [3_000, 1_200] {
            let session = LanguageModelSession(model: model, instructions: AppSummaries.instructions)
            do {
                let response = try await session.respond(to: AppSummaries.prompt(for: target, source: source, limit: limit),
                                                         options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 160))
                return AppSummary(kind: target.kind, identifier: target.identifier,
                                  text: AppSummaries.cleaned(response.content), origin: origin)
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .exceededContextWindowSize: continue
                // It won't write about this one: no phone asks again.
                case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale:
                    return AppSummary(kind: target.kind, identifier: target.identifier, text: nil, origin: origin)
                default: return nil
                }
            } catch {
                return nil
            }
        }
        return AppSummary(kind: target.kind, identifier: target.identifier, text: nil, origin: origin)
    }

    private nonisolated static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.httpAdditionalHeaders = ["Accept-Language": "en"]
        return URLSession(configuration: configuration)
    }

    /// The App Store's listing, from its public lookup (as `AppCatalog` names apps).
    private nonisolated static func appStore(_ bundle: String) async -> Fetched {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [URLQueryItem(name: "bundleId", value: bundle)]
        let session = session()
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: components.url!),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return .failed }
        return AppSummaries.appStore(lookup: data).map(Fetched.source) ?? .nothing
    }

    /// The site's home page, for the domain and then its parent's (`SiteIcons.hosts`). A host that doesn't exist or
    /// won't connect counts as having nothing (many of Apple's domains are ad and tracking hosts with no page); only
    /// being offline, or a page too slow to load, waits for another launch.
    private nonisolated static func website(_ domain: String) async -> Fetched {
        let session = session()
        defer { session.finishTasksAndInvalidate() }
        var failed = false
        for host in SiteIcons.hosts(for: domain) {
            guard let home = URL(string: "https://\(host)/") else { continue }
            let data: Data, response: URLResponse
            do {
                (data, response) = try await session.data(from: home)
            } catch let error as URLError where offline.contains(error.code) {
                return .failed
            } catch let error as URLError where error.code == .timedOut {
                failed = true
                continue
            } catch {
                continue
            }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  (http.mimeType ?? "text/html").contains("html") else { continue }
            let source = AppSummaries.website(html: String(decoding: data.prefix(600_000), as: UTF8.self))
            if !source.isEmpty { return .source(source) }
        }
        return failed ? .failed : .nothing
    }

    private nonisolated static let offline: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost,
                                                                  .dataNotAllowed, .internationalRoamingOff, .callIsActive]
}
