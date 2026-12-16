import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case speak, voices, library, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .speak: return "Create"
        case .voices: return "Voices"
        case .library: return "Library"
        case .settings: return "Settings"
        }
    }

    /// ⌘1 to ⌘4 with a keyboard (Mac, or iPad with a keyboard).
    var shortcut: KeyEquivalent {
        KeyEquivalent(Character(String((AppTab.allCases.firstIndex(of: self) ?? 0) + 1)))
    }

    var symbol: String {
        switch self {
        case .speak: return "text.bubble"
        case .voices: return "person.wave.2"
        case .library: return "waveform"
        case .settings: return "gearshape"
        }
    }
}

#if os(iOS)
/// A plain tab bar fixed to the bottom edge: full width, solid, with a hairline on top.
/// iPhone: icon over label, equal widths. iPad and wide windows: icon beside label, grouped in the middle.
struct AppTabBar: View {
    @Binding var selection: AppTab
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        HStack(spacing: sizeClass == .regular ? 8 : 0) {
            ForEach(AppTab.allCases) { tab in
                item(tab)
            }
        }
        .frame(maxWidth: sizeClass == .regular ? 560 : .infinity)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .padding(.bottom, sizeClass == .regular ? 6 : 2)
        .background {
            Theme.surface
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) { Rectangle().fill(Theme.separator).frame(height: 0.5) }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func item(_ tab: AppTab) -> some View {
        let isSelected = tab == selection
        return Button {
            selection = tab
        } label: {
            Group {
                if sizeClass == .regular {
                    HStack(spacing: 8) {
                        icon(tab, isSelected).font(.system(size: 18))
                        Text(tab.title).font(.subheadline.weight(isSelected ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    VStack(spacing: 3) {
                        icon(tab, isSelected).font(.system(size: 20)).frame(height: 24)
                        Text(tab.title).font(.caption2.weight(isSelected ? .semibold : .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                }
            }
            .foregroundStyle(isSelected ? Theme.accent : Theme.secondaryText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(tab.shortcut, modifiers: .command)
        .pointerHighlight()
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func icon(_ tab: AppTab, _ isSelected: Bool) -> some View {
        Image(systemName: tab.symbol)
            .symbolVariant(isSelected ? .fill : .none)
    }
}
#endif
