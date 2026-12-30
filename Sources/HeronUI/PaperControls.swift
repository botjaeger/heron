import HeronCore
import SwiftUI

// The Heron window's controls (Apple HIG boards): the pop-up button, the checkbox, the outlined
// icon button of the header, the search well, and the card of rows under a heading that every page
// and Settings pane is made of. One control for one action: a choice from a list is a pop-up, on or
// off is a switch in a list of settings and a checkbox in a table.

// MARK: - Pop-up button

/// The look of a pop-up button: the choice, then two chevrons, on an outlined sheet.
struct PopUpButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label.font(.system(size: 13)).foregroundStyle(Color.primary).lineLimit(1)
            HeronIconView(.popUp, size: 14, weight: 1.8).foregroundStyle(Theme.muted)
        }
        .padding(.leading, 11).padding(.trailing, 8)
        .frame(height: 26)
        .background { RoundedRectangle(cornerRadius: 6).fill(Theme.settingsSegment) }
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.rule, lineWidth: 1) }
        .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.85 : 1)
        .contentShape(Rectangle())
    }
}

/// A pop-up button: one choice of several, the chosen one shown.
struct PaperPopUp<Value: Hashable>: View {
    var title: String
    @Binding var selection: Value
    var options: [(Value, String)]

    var body: some View {
        let chosen = options.first { $0.0 == selection }?.1 ?? ""
        Menu {
            Picker(title, selection: $selection) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in Text(option.1).tag(option.0) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            Text(chosen)
        }
        .menuStyle(.button)
        .buttonStyle(PopUpButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(chosen)
    }
}

// MARK: - Checkbox

/// A paper checkbox: navy with a white check when on, an edged box when off.
struct PaperCheckbox: View {
    var title: String
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            CheckBoxMark(on: isOn).opacity(enabled ? 1 : 0.45).padding(4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// The checkbox's drawing alone, for a row or tile that is itself the button.
struct CheckBoxMark: View {
    var on: Bool
    var size: CGFloat = 16
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 5 / 16).fill(on ? Theme.navy : Theme.sheet)
            if on {
                HeronIconView(.check, size: size * 12 / 16, weight: 3.4).foregroundStyle(Color.white)
            } else {
                RoundedRectangle(cornerRadius: size * 5 / 16).strokeBorder(Theme.switchOffEdge, lineWidth: 1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Header controls

/// The header's icon button: a 30 pt outlined sheet with one glyph, named for the tooltip and VoiceOver.
struct HeaderIconStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    static let size = CGSize(width: 34, height: 32)
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.primary)
            .frame(width: Self.size.width, height: Self.size.height)
            .background { RoundedRectangle(cornerRadius: 6).fill(Theme.settingsSegment) }
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.rule, lineWidth: 1) }
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}

/// A header button that does one thing ("Add Account…").
struct HeaderIconButton: View {
    var icon: HeronIcon
    var title: String
    var action: () -> Void
    var body: some View {
        Button(action: action) { HeronIconView(icon, size: 16) }
            .buttonStyle(HeaderIconStyle())
            .help(title)
            .accessibilityLabel(title)
    }
}

/// The header's View Options: a menu of checkmark items.
struct HeaderMenu<Items: View>: View {
    var icon: HeronIcon
    var title: String
    @ViewBuilder var items: Items
    var body: some View {
        Menu {
            items
        } label: {
            Image(nsImage: icon.templateImage(size: 16))
        }
        .menuStyle(.button)
        .buttonStyle(HeaderIconStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(title)
        .accessibilityLabel(title)
    }
}

/// The search well: a glyph and a text field pressed into the sheet.
struct SearchWell: View {
    @Binding var query: String
    var focus: FocusState<Bool>.Binding
    var submit: () -> Void
    static let size = CGSize(width: 168, height: 36)

    var body: some View {
        HStack(spacing: 9) {
            HeronIconView(.search, size: 14, weight: 2).foregroundStyle(Theme.muted)
            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(focus)
                .accessibilityLabel("Search Heron")
                .onSubmit(submit)
                .onExitCommand {
                    query = ""; focus.wrappedValue = false
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    HeronIconView(.close, size: 12, weight: 2.2).foregroundStyle(Theme.muted).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 11)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(PaperWell(radius: 8, fill: Theme.settingsSelection))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: focus.wrappedValue ? 2 : 0))
    }
}

// MARK: - Groups

/// A heading over a card: the display face, with a short note at the right.
struct GroupHeading: View {
    var title: String
    var note: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(Theme.display(14)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1) }
        }
        .padding(.horizontal, 2)
    }
}

/// A card under its heading: every group of a page and of a Settings pane. `title` nil: the card alone.
struct PageGroup<Content: View>: View {
    var title: String?
    var note: String?
    /// The card's corner and ground.
    @ViewBuilder var content: Content
    init(_ title: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.note = note; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title { GroupHeading(title: title, note: note) }
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: PageMetrics.cardRadius))
                .paperSheet(Theme.settingsCard, radius: PageMetrics.cardRadius)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title ?? "")
    }
}

/// The + and − under a list whose rows can be added and removed.
struct AddRemoveBar: View {
    var addTitle: String
    var removeTitle: String
    var canRemove: Bool
    var add: () -> Void
    var remove: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            button(.plus, addTitle, action: add)
            button(.minus, removeTitle, action: remove).disabled(!canRemove)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).frame(height: 34)
        .overlay(alignment: .top) { DashedRule() }
    }

    private func button(_ icon: HeronIcon, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HeronIconView(icon, size: 14).frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(FadedIconStyle())
        .help(title).accessibilityLabel(title)
    }
}

/// A bare glyph button that dims while it is off or pressed.
struct FadedIconStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(Color.primary).opacity(!enabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
    }
}

/// The measures the window's pages share.
enum PageMetrics {
    static let cardRadius: CGFloat = 5
    /// Room round a page's content.
    static let side: CGFloat = 20
    static let top: CGFloat = 8
    static let bottom: CGFloat = 24
    /// Room between two groups.
    static let gap: CGFloat = 20
    /// A Settings pane's column; a wider window centres it.
    static let settingsWidth: CGFloat = 680
    /// The widest a page's content grows; a wider window centres it.
    static let widest: CGFloat = 1240
    /// Groups go side by side and tiles three in a row from this content width.
    static let sideBySide: CGFloat = 640
}
