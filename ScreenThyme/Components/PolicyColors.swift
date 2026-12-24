import SwiftUI
import ThymeCore

extension PolicyColor {
    /// How the app shows it: the system's color of that name, which suits light and dark.
    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .green: .green
        case .teal: .teal
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .brown: .brown
        }
    }
}

/// Chooses a favorite policy's color, or none: a swatch for each, the chosen one with a checkmark.
struct PolicyColorPicker: View {
    let selection: PolicyColor?
    let choose: (PolicyColor?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Color")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 4) {
                swatch(nil)
                ForEach(PolicyColor.allCases, id: \.self) { swatch($0) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func swatch(_ color: PolicyColor?) -> some View {
        let chosen = color == selection
        return Button {
            if !chosen { choose(color) }
        } label: {
            ZStack {
                if let color {
                    Circle().fill(color.color)
                    if chosen { Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.white) }
                } else {
                    // `Color.secondary`: `.secondary` alone is a lighter shade of the button's tint.
                    Circle().strokeBorder(Color.secondary, lineWidth: 1.5)
                    Image(systemName: chosen ? "checkmark" : "line.diagonal").font(.footnote.bold())
                        .foregroundStyle(Color.secondary)
                }
            }
            .frame(width: 30, height: 30)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        // Not the Form's style, which makes the whole row one button.
        .buttonStyle(.borderless)
        .accessibilityLabel(color?.label ?? "No color")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
