import CloudKit
import Foundation
import ThymeCore

extension AppBuild {
    /// This build, as project.yml's "Stamp the build" script wrote it into the Info.plist. A build without the stamp
    /// (Xcode skipped the script?) falls back to the executable's date, as the bug report did before.
    static let current: AppBuild = {
        let info = Bundle.main.infoDictionary ?? [:]
        let iso = ISO8601DateFormatter()
        func date(_ key: String) -> Date? { (info[key] as? String).flatMap { iso.date(from: $0) } }
        let executableDate = Bundle.main.executableURL
            .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        return AppBuild(builtAt: date("STBuiltAt") ?? executableDate ?? .distantPast,
                        commit: info["STCommit"] as? String, mainCommit: info["STMainCommit"] as? String,
                        mainDate: date("STMainDate"))
    }()
}

extension AppBuild {
    /// "Nov 28, 9:50 AM · main 1a2b3c4": the date of the newest `main` commit it contains, else when it was built.
    var summary: String {
        let date = (mainDate ?? builtAt).formatted(date: .abbreviated, time: .shortened)
        if let mainCommit { return "\(date) · main \(mainCommit)" }
        return "built \(date)" + (commit.map { " · \($0)" } ?? "")
    }
}

extension AppModel {
    /// This phone's build as it would save it now; nil before it has a role.
    var phoneBuild: PhoneBuild? {
        switch config.role {
        case .kid:
            guard let kid = config.kid else { return nil }
            return PhoneBuild(id: BugReportQueue.phoneID, role: .kid, name: kid.displayName, kidID: kid.id,
                              build: .current, seenAt: Date())
        case .parent:
            return PhoneBuild(id: BugReportQueue.phoneID, role: .parent, name: senderName, kidID: nil, build: .current,
                              seenAt: Date())
        case .unset:
            return nil
        }
    }

    /// Saves this phone's build (`PhoneBuild.<phone id>`) when it, the phone's name or role changed, or a day has
    /// passed, so parents' phones can tell who is behind (`BuildCheck`). At launch, coming to the foreground and (on a
    /// kid's phone) background refresh.
    func publishBuild() async {
        guard let build = phoneBuild, let store else { return }
        // This phone's own entry is current at once, even offline.
        data.ingest(IngestBatch(phoneBuilds: [build]))
        let key = "publishedPhoneBuild"
        let saved = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder.thyme.decode(PhoneBuild.self, from: $0) }
        if let saved, saved.isSame(as: build), build.seenAt.timeIntervalSince(saved.seenAt) < 24 * 3600 { return }
        do {
            try await store.save([build])
            UserDefaults.standard.set(try? JSONEncoder.thyme.encode(build), forKey: key)
        } catch {
            // Retried at the next launch or refresh.
            if (error as? CKError)?.isOffline != true {
                try? AppGroup.journal.append(.note("build not saved: \(error)"))
            }
        }
    }
}
