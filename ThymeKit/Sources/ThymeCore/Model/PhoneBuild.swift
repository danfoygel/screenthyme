import Foundation

/// Which ScreenThyme build a phone runs, as the build stamped it into the app's Info.plist (project.yml's
/// "Stamp the build" script). Every development build says "0.1.0 (1)", so the version can't tell them apart.
public struct AppBuild: Codable, Sendable, Hashable {
    public var builtAt: Date
    /// The checkout's commit (`git rev-parse --short HEAD`), with "-dirty" when it had uncommitted changes.
    public var commit: String?
    /// The newest commit of `main` the build contains (`git merge-base HEAD origin/main`), and its date: what "latest"
    /// compares, so a build from a branch behind `main` counts as older however recent it is.
    public var mainCommit: String?
    public var mainDate: Date?

    public init(builtAt: Date, commit: String? = nil, mainCommit: String? = nil, mainDate: Date? = nil) {
        self.builtAt = builtAt
        self.commit = commit
        self.mainCommit = mainCommit
        self.mainDate = mainDate
    }
}

/// One phone's build, kid's or parent's, saved by the phone itself at launch (`PhoneBuild.<phone id>`). Parents' phones
/// compare them (`BuildCheck`). A per-phone record, so a parent's phone can tell more about itself here later.
public struct PhoneBuild: Codable, Sendable, Hashable, Identifiable {
    /// The phone's own id (the one its bug reports carry).
    public var id: UUID
    public var role: LinkRole
    /// The kid's name, or what the parent's kids call them.
    public var name: String
    /// On a kid's phone: the kid it captures for.
    public var kidID: UUID?
    public var build: AppBuild
    /// When the phone last saved this; phones not seen for a while are left out (`BuildCheck.forgetAfter`).
    public var seenAt: Date

    public init(id: UUID, role: LinkRole, name: String, kidID: UUID?, build: AppBuild, seenAt: Date) {
        self.id = id
        self.role = role
        self.name = name
        self.kidID = kidID
        self.build = build
        self.seenAt = seenAt
    }

    /// The same phone, name and build: no need to save it again until a day has passed.
    public func isSame(as other: PhoneBuild) -> Bool {
        id == other.id && role == other.role && name == other.name && kidID == other.kidID && build == other.build
    }
}
