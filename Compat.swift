import SwiftUI

// Crate's Intel build runs on macOS 12. These stand in for the newer SwiftUI pieces the app uses, choosing the
// current one where it exists.

/// FlowLayout from macOS 13; before that, the same wrapping built from alignment guides.
struct Flow<Content: View>: View {
    var spacing: CGFloat = 8
    /// Between lines; the same as `spacing` unless set.
    var lineSpacing: CGFloat?
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 13, *) {
            FlowLayout(spacing: spacing, lineSpacing: lineSpacing) { content }
        } else {
            _VariadicView.Tree(LegacyFlow(spacing: spacing, lineSpacing: lineSpacing ?? spacing)) { content }
        }
    }
}

private struct LegacyFlow: _VariadicView_MultiViewRoot {
    let spacing: CGFloat
    let lineSpacing: CGFloat

    func body(children: _VariadicView.Children) -> some View {
        LegacyFlowBody(children: children, spacing: spacing, lineSpacing: lineSpacing)
    }
}

private struct LegacyFlowBody: View {
    let children: _VariadicView.Children
    let spacing: CGFloat
    let lineSpacing: CGFloat
    @State private var height: CGFloat = 0

    var body: some View {
        GeometryReader { space in arranged(width: space.size.width) }
            .frame(height: height)
    }

    /// Each child is placed by its alignment guides, left to right, starting a new line when the next doesn't fit.
    private func arranged(width: CGFloat) -> some View {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        let last = children.last?.id
        return ZStack(alignment: .topLeading) {
            ForEach(children) { child in
                child
                    .alignmentGuide(.leading) { size in
                        if x > 0 && x + size.width > width {
                            x = 0
                            y += lineHeight + lineSpacing
                            lineHeight = 0
                        }
                        let left = x
                        lineHeight = max(lineHeight, size.height)
                        x = child.id == last ? 0 : x + size.width + spacing
                        return -left
                    }
                    .alignmentGuide(.top) { _ in
                        let top = y
                        if child.id == last { y = 0; lineHeight = 0 }
                        return -top
                    }
            }
        }
        .background(GeometryReader { space in Color.clear.preference(key: FlowHeight.self, value: space.size.height) })
        .onPreferenceChange(FlowHeight.self) { height = $0 }
    }
}

private struct FlowHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Whichever of the two that fits across, like ViewThatFits; before macOS 13, always the second.
struct FirstThatFits<Wide: View, Narrow: View>: View {
    @ViewBuilder var wide: Wide
    @ViewBuilder var narrow: Narrow

    var body: some View {
        if #available(macOS 13, *) {
            ViewThatFits(in: .horizontal) { wide; narrow }
        } else {
            narrow
        }
    }
}

extension View {
    /// Runs `action` when `value` changes.
    @ViewBuilder func onChanged<Value: Equatable>(_ value: Value, _ action: @escaping () -> Void) -> some View {
        #if compiler(>=5.9)
        if #available(macOS 14, *) {
            onChange(of: value) { action() }
        } else {
            onChange(of: value) { _ in action() }
        }
        #else
        onChange(of: value) { _ in action() }
        #endif
    }

    @ViewBuilder func spaced(_ tracking: CGFloat) -> some View {
        if #available(macOS 13, *) { self.tracking(tracking) } else { self }
    }

    /// A menu that looks like a button.
    @ViewBuilder func buttonMenu() -> some View {
        if #available(macOS 13, *) { menuStyle(.button) } else { menuStyle(.borderlessButton) }
    }

    /// The main button. macOS 12 writes dark text on the app's blue, so there Crate draws its own.
    @ViewBuilder func prominentButton() -> some View {
        if #available(macOS 13, *) { buttonStyle(.borderedProminent) } else { buttonStyle(LegacyProminentButtonStyle()) }
    }

    /// For a label macOS 12 would write in dark text on the app's blue.
    @ViewBuilder func whiteOnAccent() -> some View {
        if #available(macOS 13, *) { self } else { foregroundColor(.white) }
    }

    @ViewBuilder func windowToolbarBackground(_ color: Color) -> some View {
        if #available(macOS 13, *) {
            toolbarBackground(color, for: .windowToolbar).toolbarBackground(.visible, for: .windowToolbar)
        } else {
            self
        }
    }
}

private struct LegacyProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { StyledButton(configuration: configuration) }

    private struct StyledButton: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size

        var body: some View {
            let large = size == .large
            let shape = RoundedRectangle(cornerRadius: large ? 7 : 5, style: .continuous)
            configuration.label
                .foregroundStyle(Color.white)
                .padding(.horizontal, large ? 14 : 10)
                .padding(.vertical, large ? 6 : 3)
                .background(shape.fill(accent))
                .brightness(configuration.isPressed ? -0.1 : 0)
                .opacity(enabled ? 1 : 0.45)
                .contentShape(shape)
        }
    }
}

/// `Task.sleep(for:)` from macOS 13.
func pause(milliseconds: UInt64) async throws {
    try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
}

/// A column when `vertical`, else a row, keeping its children's state across the switch from macOS 13.
struct Stack<Content: View>: View {
    let vertical: Bool
    var columnAlignment = HorizontalAlignment.leading
    var rowAlignment = VerticalAlignment.center
    let spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 13, *) {
            let layout = vertical ? AnyLayout(VStackLayout(alignment: columnAlignment, spacing: spacing)) : AnyLayout(HStackLayout(alignment: rowAlignment, spacing: spacing))
            layout { content }
        } else if vertical {
            VStack(alignment: columnAlignment, spacing: spacing) { content }
        } else {
            HStack(alignment: rowAlignment, spacing: spacing) { content }
        }
    }
}

/// A text field that grows to a few lines from macOS 13, and stays on one line before.
struct GrowingField: View {
    let title: String
    @Binding var text: String
    let lines: ClosedRange<Int>

    var body: some View {
        if #available(macOS 13, *) {
            TextField(title, text: $text, axis: .vertical).lineLimit(lines)
        } else {
            TextField(title, text: $text)
        }
    }
}

extension View {
    /// Keeps room for `lines` lines even when the text is shorter, from macOS 13.
    @ViewBuilder func reservingLines(_ lines: Int) -> some View {
        if #available(macOS 13, *) { lineLimit(lines, reservesSpace: true) } else { lineLimit(lines) }
    }
}

#if compiler(<5.9)
// Xcode 14 (the newest on macOS 12) lacks `.snappy`; this is the spring it stands for.
extension Animation {
    static var snappy: Animation { .spring(response: 0.5, dampingFraction: 0.85) }
}
#endif
