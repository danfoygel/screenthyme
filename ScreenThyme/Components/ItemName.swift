import FamilyControls
import ManagedSettings
import SwiftUI
import ThymeCore

/// An app's or website's name: Apple's label for its token (icon and name), else a nickname (a parent's name for it,
/// `AppNames`), the App Store's name or a readable form of the bundle ID or domain, with the icon `AppCatalog` found,
/// else the token's (a gray tile when there's neither). An icon a parent chose (`AppIcon`) comes first, taking the
/// place of the token's beside the token's name.
///
/// Outside a `List`, rows of small text are shorter than an icon, and Apple's token labels draw theirs at a fixed size
/// whatever the font: pass `iconSlot` to give every icon that square, and a name with no icon an empty one, so stacked
/// rows don't overlap and their names line up.
struct ItemName: View {
    let item: TrackedItem?
    var showIcon = true
    var iconSlot: CGFloat?
    /// The name as text, instead of Apple's token label (which can draw nothing for an app this phone lacks).
    var name: String?

    var body: some View {
        if let item {
            if showIcon, let custom = AppCatalog.shared.customIcon(for: item) {
                slotted(Label {
                    if let name { Text(name) }
                    else if item.nickname == nil, let title = tokenTitle(item) { title } else { Text(Self.plainName(for: item)) }
                } icon: {
                    iconView(.image(custom))
                })
            } else if name == nil, item.nickname == nil, let label = tokenLabel(item) {
                label
            } else {
                let name = name ?? Self.plainName(for: item)
                if showIcon,
                   let icon = ItemIcon.icon(for: item) {
                    slotted(Label {
                        Text(name)
                    } icon: {
                        iconView(icon)
                    })
                } else {
                    placeheld(Text(name))
                }
            }
        } else {
            placeheld(Text("Unknown app").foregroundStyle(.secondary))
        }
    }

    /// A name with no icon: with an `iconSlot`, an empty slot before it.
    @ViewBuilder
    private func placeheld<V: View>(_ name: V) -> some View {
        if showIcon, let iconSlot {
            Label { name } icon: { Color.clear }.labelStyle(IconSlotLabelStyle(size: iconSlot))
        } else {
            name
        }
    }

    @ViewBuilder
    private func slotted<V: View>(_ label: V) -> some View {
        if let iconSlot {
            label.labelStyle(IconSlotLabelStyle(size: iconSlot))
        } else {
            label
        }
    }

    /// The name as text: a nickname, the App Store's name or a readable form of the bundle ID or domain.
    static func plainName(for item: TrackedItem) -> String {
        item.nickname ?? AppCatalog.shared.entries[item.identifier]?.name ?? item.displayName
    }

    private func iconView(_ icon: AppCatalog.Icon) -> some View { ItemIcon(icon: icon) }

    private func tokenLabel(_ item: TrackedItem) -> AnyView? {
        switch item.kind {
        case .app: TokenCoding.application(item.tokenData).map { styled(Label($0)) }
        case .domain: TokenCoding.webDomain(item.tokenData).map { styled(Label($0)) }
        case .category: TokenCoding.category(item.tokenData).map { styled(Label($0)) }
        }
    }

    /// Apple's name for the item's token, without its icon.
    private func tokenTitle(_ item: TrackedItem) -> AnyView? {
        switch item.kind {
        case .app: TokenCoding.application(item.tokenData).map { AnyView(Label($0).labelStyle(.titleOnly)) }
        case .domain: TokenCoding.webDomain(item.tokenData).map { AnyView(Label($0).labelStyle(.titleOnly)) }
        case .category: nil
        }
    }

    private func styled<V: View>(_ label: V) -> AnyView {
        guard showIcon else { return AnyView(label.labelStyle(.titleOnly)) }
        return AnyView(slotted(label))
    }
}

/// An app's or website's icon alone, `size` points square: the size of the icons in lists unless given.
struct ItemIcon: View {
    let icon: AppCatalog.Icon
    var size: CGFloat = 22

    var body: some View {
        switch icon {
        case let .remote(url):
            AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.secondary.opacity(0.2) }
                .frame(width: size, height: size)
                .clipShape(shape)
        case let .image(image):
            Image(uiImage: image).resizable().scaledToFit()
                .frame(width: size, height: size)
                .clipShape(shape)
        case let .token(token):
            // Apple draws a token's icon at one size: a larger one is scaled up.
            if size == 22 {
                Label(token).labelStyle(.iconOnly)
            } else {
                Label(token).labelStyle(.iconOnly).scaleEffect(size / 22).frame(width: size, height: size)
            }
        case let .symbol(name):
            Image(systemName: name)
                .font(.system(size: size * 15 / 22))
                .foregroundStyle(Color(white: 0.35))
                .frame(width: size, height: size)
                .background(LinearGradient(colors: [Color(white: 0.9), Color(white: 0.7)], startPoint: .top, endPoint: .bottom),
                            in: shape)
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: size * 5 / 22) }

    /// The icon `AppCatalog` found, else an app's token's, else a gray tile.
    static func icon(for item: TrackedItem) -> AppCatalog.Icon? {
        AppCatalog.shared.icon(for: item)
            ?? (item.kind == .app ? TokenCoding.application(item.tokenData).map(AppCatalog.Icon.token) : nil)
            ?? .placeholder(for: item.kind)
    }
}

/// A label whose icon takes a fixed square, so rows are at least that tall and their titles line up.
private struct IconSlotLabelStyle: LabelStyle {
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.frame(width: size, height: size)
            configuration.title
        }
    }
}

/// A parent's group of apps (`ItemGroup`), as lists show it.
struct GroupName: View {
    let group: ItemGroup

    var body: some View {
        Label(group.name, systemImage: group.isCategory ? "square.grid.2x2.fill" : "square.stack.3d.up.fill")
    }
}

enum Format {
    static func minutes(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// To the nearest quarter hour: "10¼ hours".
    static func hours(_ interval: TimeInterval) -> String {
        let quarters = Int((interval / 900).rounded())
        let whole = quarters / 4, fraction = ["", "¼", "½", "¾"][quarters % 4]
        if whole == 0 { return fraction.isEmpty ? "0 hours" : "\(fraction) hour" }
        return whole == 1 && fraction.isEmpty ? "1 hour" : "\(whole)\(fraction) hours"
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// A minute of the day as a time: "3:30 PM".
    static func clock(_ minuteOfDay: Int) -> String {
        time(Calendar.current.date(byAdding: .minute, value: minuteOfDay, to: Calendar.current.startOfDay(for: Date()))!)
    }

    /// A mode's time: "Tue–Fri 3:30 PM – 4:45 PM".
    static func modeTime(_ time: ModeTime) -> String {
        "\(ModeTime.days(time.weekdays)) \(clock(time.startMinute)) – \(clock(time.endMinute))"
    }

        static func relative(_ date: Date) -> String {
        date.formatted(.relative(presentation: .named))
    }
}

extension Kid {
    var color: Color {
        [Color.blue, .orange, .green, .purple, .pink, .teal][abs(colorIndex) % 6]
    }
}
