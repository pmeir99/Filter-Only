import SwiftUI

struct SettingsTabs<Tab: RawRepresentable & Hashable>: View where Tab.RawValue == String {
    let items: [Tab]
    @Binding var selection: Tab
    var accessibilityTitle = "Settings sections"
    @FocusState private var focused: Tab?
    @Namespace private var indicator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        surface
            .accessibilityElement(children: .contain)
            .accessibilityLabel(accessibilityTitle)
            .onMoveCommand { direction in
                guard let focused, let index = items.firstIndex(of: focused) else { return }
                let next: Int
                switch direction {
                case .left: next = index - 1
                case .right: next = index + 1
                default: return
                }
                guard items.indices.contains(next) else { return }
                selection = items[next]
                self.focused = items[next]
            }
    }

    @ViewBuilder private var surface: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), !reduceTransparency {
            controls.glassEffect(.regular, in: Capsule())
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    @ViewBuilder private var fallback: some View {
        if reduceTransparency {
            controls.background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                .overlay { Capsule().strokeBorder(Color(nsColor: .separatorColor)) }
        } else {
            controls.background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.quaternary) }
        }
    }

    private var controls: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                Button {
                    selection = item
                } label: {
                    Text(item.rawValue)
                        .font(.callout.weight(item == selection ? .semibold : .regular))
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .background {
                            if item == selection {
                                Capsule().fill(Color.accentColor.opacity(0.22))
                                    .overlay { Capsule().strokeBorder(Color.accentColor.opacity(0.45)) }
                                    .matchedGeometryEffect(id: "settings-tab", in: indicator)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: item)
                .accessibilityIdentifier("settingsTab-" + item.rawValue)
                .accessibilityAddTraits(item == selection ? .isSelected : [])
            }
        }.padding(4)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: selection)
    }
}
