import AppKit
import SwiftUI

/// A switch drawn as a key of a Braun radio, on the panel: the function printed on the key, and a small light
/// beside it that comes on with it (My Bright Shadow, `BraunTeclas`). The light only confirms: off, the key stands
/// up and its light is out; on, it sinks and the light is the orange. It is a native `Toggle` underneath, with its
/// keyboard and accessibility. It fills the width it is given: one column for Auto and Fix.
struct LightKeyToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LightKey(configuration: configuration)
    }

    private struct LightKey: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let on = configuration.isOn
            Button {
                configuration.isOn.toggle()
            } label: {
                HStack(spacing: Space.close) {
                    Circle()
                        .fill(on ? Palette.light : Palette.dim.opacity(Alpha.half))
                        .frame(width: Size.keyLight, height: Size.keyLight)
                        .shadow(color: on ? Palette.light.opacity(Alpha.half) : .clear, radius: Size.keyLight / 2)
                    configuration.label
                        .font(Typeface.caption())
                        .kerning(Typeface.printedKerning / 2)
                        .textCase(.uppercase)
                        .lineLimit(1)
                        .foregroundStyle(on ? Palette.ink : Palette.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: Size.key)
                .background(
                    RoundedRectangle(cornerRadius: Corner.fine)
                        .fill(LinearGradient(colors: on ? [Palette.face, Palette.ring.opacity(Alpha.almost)]
                                                        : [Palette.highlight.opacity(Alpha.almost), Palette.face],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: Corner.fine)
                            .strokeBorder(Palette.ring, lineWidth: Stroke.hairline))
                )
                .keyShadow(pressed: on)
                .offset(y: on ? Stroke.hairline : 0)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : Alpha.disabled)
            .accessibilityValue(on ? Text("On") : Text("Off"))
        }
    }
}

/// A native pop-up button (`NSPopUpButton`) that takes the whole width it is given, so that it fills its columns
/// like the other controls. SwiftUI's menu-style `Picker` keeps the width of its longest item instead.
struct ColumnPopUp<Value: Hashable>: NSViewRepresentable {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let titles = options.map(\.title)
        if button.itemTitles != titles {
            button.removeAllItems()
            button.addItems(withTitles: titles)
        }
        if let index = options.firstIndex(where: { $0.value == selection }), button.indexOfSelectedItem != index {
            button.selectItem(at: index)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: nsView.intrinsicContentSize.height)
    }

    final class Coordinator: NSObject {
        var parent: ColumnPopUp

        init(_ parent: ColumnPopUp) { self.parent = parent }

        @objc func changed(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            guard parent.options.indices.contains(index) else { return }
            parent.selection = parent.options[index].value
        }
    }
}
