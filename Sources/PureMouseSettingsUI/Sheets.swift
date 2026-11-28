import AppKit
import PureMouseAppSupport
import PureMouseKit
import SwiftUI

/// What a sheet edits: a button, or one direction of a gesture button.
struct BindingTarget: Hashable {
    let button: String
    var direction: String?
    /// The app whose binding this is (`apps.<key>`), or nil for the global one.
    var app: String?
    /// What the sheet calls the control, where it is not a button ("turning the thumb wheel left").
    var label: String?
    /// The app's display name, for an app's binding ("Safari").
    var appName: String?

    var title: String {
        if let label { return label }
        let name = NamedButton.title(forKey: button)
        guard let direction else { return name }
        return "\(name), \(Gesture.label(direction).lowercased())"
    }

    /// The control in a sentence: "the top button", "the gesture button", "control 0x00c3".
    var spokenName: String {
        if let label { return label }
        return switch NamedButton(rawValue: button) {
        case .gesture: "the gesture button"
        case .back: "the back button"
        case .forward: "the forward button"
        case .top: "the top button"
        case .dpiButton: "the DPI button"
        case .middle: "the wheel button"
        case .thumbPanel: "the thumb panel"
        case nil: "control \(button)"
        }
    }

    /// A sheet's subtitle, naming the control and the app: "For the top button in Safari.",
    /// "For the gesture button, move up."
    var subtitle: String {
        var text = "For \(spokenName)"
        if let appName { text += " in \(appName)" }
        if let direction, label == nil { text += ", \(Gesture.label(direction).lowercased())" }
        return text + "."
    }
}

struct SheetRequest: Identifiable {
    /// An action with an editor of its own, in the picker's Custom section in this order. A new
    /// one is a case here, its editor in `ActionEditor`, and its `ButtonAction`.
    enum Kind: CaseIterable {
        case shortcut, script, open, runShortcut, menuItem, insertText, sequence

        /// The picker entry's id, which is also the config key of the action the editor starts on
        /// (Run Script's AppleScript; its Shell writes `run`).
        var entryID: String {
            switch self {
            case .shortcut: "keys"
            case .script: "applescript"
            case .open: "open"
            case .runShortcut: "runShortcut"
            case .menuItem: "menu"
            case .insertText: "text"
            case .sequence: "sequence"
            }
        }

        var entryLabel: String {
            switch self {
            case .shortcut: "Keyboard Shortcut…"
            case .script: ScriptSheet.title + "…"
            case .open: OpenSheet.title + "…"
            case .runShortcut: RunShortcutSheet.title + "…"
            case .menuItem: MenuItemSheet.title + "…"
            case .insertText: InsertTextSheet.title + "…"
            case .sequence: SequenceSheet.title + "…"
            }
        }

        var symbol: String {
            switch self {
            case .shortcut: "keyboard"
            case .script: "scroll"
            case .open: "arrow.up.forward.app"
            case .runShortcut: "square.2.layers.3d"
            case .menuItem: "filemenu.and.selection"
            case .insertText: "text.cursor"
            case .sequence: "list.number"
            }
        }

        /// Whether `action` is this editor's, so the picker marks the entry and the editor starts from it.
        func edits(_ action: ButtonAction) -> Bool { value(of: action) != nil }

        /// What the editor starts from: `action`'s own value when it is this kind's, else nothing.
        func value(of action: ButtonAction) -> String? {
            switch (self, action) {
            case (.shortcut, .keys(let spec)), (.script, .appleScript(let spec)), (.script, .run(let spec)),
                 (.open, .open(let spec)), (.runShortcut, .runShortcut(let spec)), (.insertText, .insertText(let spec)): spec
            case (.menuItem, .menuItem(let path)): MenuPath.text(path)
            // The steps come from `current`; the value is the name.
            case (.sequence, .sequence(_, let label)): label ?? ""
            default: nil
            }
        }
    }

    let kind: Kind
    let target: BindingTarget
    let initial: String
    /// The binding the editor opened on, for an editor that writes more than one form (Run Script
    /// opens a `run` binding in Shell) or keeps what it opened on (Menu Item's titles).
    let current: ButtonAction
    var id: String { "\(kind)\(target.app ?? "")\(target.button)\(target.direction ?? "")" }

    init(kind: Kind, target: BindingTarget, initial: String, current: ButtonAction = .standard) {
        self.kind = kind
        self.target = target
        self.initial = initial
        self.current = current
    }

    /// The editor for `kind`, starting from `current` when it is that kind's action.
    init(kind: Kind, target: BindingTarget, current: ButtonAction) {
        self.init(kind: kind, target: target, initial: kind.value(of: current) ?? "", current: current)
    }
}

extension EnvironmentValues {
    /// Where an action editor goes when it closes, set while it stands in for a Sequence's steps
    /// (`SequenceSheet`): back to them. Nil for an editor that is a sheet of its own.
    @Entry var closeEditor: (@MainActor () -> Void)? = nil
}

/// Closes an action editor: its sheet, or, inside the Sequence sheet, back to the steps
/// (`closeEditor`). The editors call it as they would `dismiss`.
struct CloseEditor: DynamicProperty {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeEditor) private var back

    @MainActor func callAsFunction() {
        if let back { back() } else { dismiss() }
    }
}

/// Records a keyboard shortcut. The recorder leads; typing it as the config spells it is behind
/// "Enter as Text…", or shows once a recording ends on modifiers alone (`ShortcutRecorder`).
struct ShortcutSheet: View {
    static let title = "Keyboard Shortcut"
    static let enterAsText = "Enter as Text…"
    static let typingPrompt = "Or enter it, such as ctrl+left"
    static let caption = "macOS keeps some shortcuts, such as ⌃←. Enter those instead."
    static let syntaxError = "Use cmd, shift, opt or ctrl with a key, such as a, 4, left, f11, space or return."

    let request: SheetRequest
    let save: (String) -> Void
    var dismiss = CloseEditor()  // internal: a private one makes the memberwise init private

    @State private var recorder = ShortcutRecorder()
    @State private var typed = ""
    @FocusState private var typing: Bool
    /// "Enter as Text…" was pressed.
    @State private var typingRequested = false

    /// The text field and its caption show once asked for, or when a recording ended on modifiers.
    private var showsTyping: Bool { typingRequested || recorder.endedOnModifiers }

    private var typedValid: Bool { ShortcutCheck.isValid(typed) }

    /// Shows the text field and moves focus to it on the next turn, once the field is in the view.
    private func revealTyping() {
        typingRequested = true
        DispatchQueue.main.async { typing = true }
    }

    /// The spec Save writes: the typed one while that field has text, else the recorded one.
    private var result: String? {
        if !typed.isEmpty { return typedValid ? typed.lowercased() : nil }
        return recorder.spec
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title).font(.headline)
                Text(request.target.subtitle).foregroundStyle(.secondary)
            }
            RecorderField(recorder: recorder)
            if showsTyping {
                VStack(alignment: .leading, spacing: 4) {
                    TextField(Self.typingPrompt, text: $typed)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .focused($typing)
                        .onChange(of: typing) { _, focused in if focused { recorder.stop() } }
                        .accessibilityLabel("Enter the shortcut")
                    Text(Self.caption)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !typed.isEmpty {
                        if typedValid, let display = Shortcut.display(typed) {
                            Label(display, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                                .labelStyle(StatusLabelStyle())
                        } else {
                            Label {
                                Text(Self.syntaxError)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                            }
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                HStack {
                    Button(Self.enterAsText) { revealTyping() }
                        .buttonStyle(.bordered)
                    Spacer(minLength: 0)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    if let result { save(result) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(result == nil || recorder.recording)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            if Shortcut.isValid(request.initial) { recorder.spec = request.initial }
            recorder.start()
            // A sheet may give its first text field focus as it opens, which stopped the recording
            // and showed a focus ring. Recording comes first; a click on the field still switches
            // to typing.
            DispatchQueue.main.async {
                typing = false
                recorder.start()
            }
            #if DEBUG
            if DevHooks.shortcutTextRequested { typingRequested = true }
            #endif
        }
        // A recording that ended on modifiers alone moves on to typing, as "Enter as Text…" does.
        .onChange(of: recorder.endedOnModifiers) { _, ended in if ended { revealTyping() } }
        .onDisappear { recorder.stop() }
    }
}

/// Holds a local key monitor only while recording.
@MainActor @Observable
final class ShortcutRecorder {
    var spec: String?
    private(set) var recording = false
    /// Modifiers held so far, shown while recording.
    private(set) var held: Shortcut.Modifiers = []
    /// Set when a recording ended on modifiers alone (`endsWithoutKey`). macOS keeps some shortcuts,
    /// and their key often never reaches the app, so the sheet then offers to enter the text.
    private(set) var endedOnModifiers = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var resignObservers: [any NSObjectProtocol] = []

    /// Whether a change from `held` to `now` ends a recording with no key: some modifiers were held
    /// and now none are.
    static func endsWithoutKey(held: Shortcut.Modifiers, now: Shortcut.Modifiers) -> Bool {
        !held.isEmpty && now.isEmpty
    }

    func start() {
        guard monitor == nil else { return }
        recording = true
        held = []
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            // Local monitors run on the main thread.
            nonisolated(unsafe) let event = event
            nonisolated(unsafe) var result: NSEvent? = event
            // handle returns nil for an event it consumed; only a released recorder passes it on.
            MainActor.assumeIsolated {
                if let self { result = self.handle(event) }
            }
            return result
        }
        // A reserved shortcut that moves focus (⌘Space, ⌃←, Mission Control) deactivates the app
        // while its modifier is down, so the release never arrives here.
        let center = NotificationCenter.default
        resignObservers = [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.resigned() }
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        resignObservers.forEach { NotificationCenter.default.removeObserver($0) }
        resignObservers = []
        recording = false
        held = []
    }

    /// The app or the window lost focus. With modifiers down the release will not arrive, so this
    /// ends the recording as if they had been released: the sheet then offers the text field. With
    /// none down, recording goes on.
    func resigned() {
        guard recording, !held.isEmpty else { return }
        endedOnModifiers = true
        stop()
    }

    /// The modifiers now held; a release of all of them with no key ends the recording.
    func modifiersChanged(to modifiers: Shortcut.Modifiers) {
        if Self.endsWithoutKey(held: held, now: modifiers) {
            endedOnModifiers = true
            stop()
        } else {
            held = modifiers
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        let modifiers = Self.modifiers(event.modifierFlags)
        if event.type == .flagsChanged {
            modifiersChanged(to: modifiers)
            return nil
        }
        // Plain Escape stops recording (and leaves the sheet's Cancel to a second press).
        if event.keyCode == 53, modifiers.isEmpty {
            stop()
            return nil
        }
        guard let recorded = Shortcut.spec(keyCode: event.keyCode, modifiers: modifiers) else {
            NSSound.beep()
            return nil
        }
        spec = recorded
        stop()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: "Recorded \(Shortcut.spoken(recorded))",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        return nil
    }

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> Shortcut.Modifiers {
        var modifiers: Shortcut.Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        return modifiers
    }
}

/// The recorder's field: shows the shortcut in ⌃⌥⇧⌘ glyphs; press it to record again.
///
/// A `.bordered` button, since no system control records a shortcut: a text field takes typed
/// characters, not a ⌘ or ⌃ chord, and SwiftUI's `KeyboardShortcut` only declares one. The sheet
/// listens through a local key monitor (`ShortcutRecorder`) while this reads "Recording…".
struct RecorderField: View {
    let recorder: ShortcutRecorder

    static let idle = "Record Shortcut"
    static let recording = "Recording…"

    var body: some View {
        Button {
            recorder.recording ? recorder.stop() : recorder.start()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: recorder.recording ? "record.circle" : "keyboard")
                    .symbolRenderingMode(.hierarchical)
                    .accessibilityHidden(true)
                Text(displayText)
                    .font(.title3)
                    .foregroundStyle(recorder.spec == nil || recorder.recording && recorder.held.isEmpty ? .secondary : .primary)
                // Once modifiers are held they replace the word, so say it beside them.
                if recorder.recording && !recorder.held.isEmpty {
                    Text(Self.recording).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
        // While recording, the field listens through its own monitor and draws its own state;
        // the sheet focuses it on open, which would otherwise ring it before any key is pressed.
        .focusEffectDisabled(recorder.recording)
        .accessibilityLabel("Shortcut")
        .accessibilityValue(recorder.spec.map(Shortcut.spoken) ?? "None")
        .accessibilityHint(recorder.recording ? "Press the shortcut now" : "Records a new shortcut")
    }

    /// "Recording…" until a modifier is held, then the held modifiers; idle, the shortcut, else
    /// "Record Shortcut".
    private var displayText: String {
        if recorder.recording {
            let names = [(Shortcut.Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
                .filter { recorder.held.contains($0.0) }.map(\.1)
            return names.isEmpty ? Self.recording : names.joined()
        }
        return recorder.spec.flatMap(Shortcut.display) ?? Self.idle
    }
}

/// Edits a Run Script action: an AppleScript (`applescript`) or a shell command (`run`), one editor
/// with a switch between the two. A `run` binding opens in Shell and saves back as `run`; anything
/// else opens in AppleScript. Save writes the script without the spaces and line breaks around it.
struct ScriptSheet: View {
    /// The switch's choices, in its order.
    enum Language: CaseIterable, Hashable {
        case appleScript, shell

        /// The language `action` is written in, or nil when it is not a script.
        init?(_ action: ButtonAction) {
            switch action {
            case .appleScript: self = .appleScript
            case .run: self = .shell
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .appleScript: "AppleScript"
            case .shell: "Shell"
            }
        }

        var prompt: String {
            switch self {
            case .appleScript: #"tell application "Music" to playpause"#
            case .shell: "open -a Safari"
            }
        }

        var caption: String {
            switch self {
            case .appleScript: ScriptSheet.appleScriptCaption
            case .shell: ScriptSheet.shellCaption
            }
        }

        /// The text field's name for VoiceOver, never a segment's title: the switch and the field
        /// sit side by side in the sheet, and two controls must not share a name.
        var fieldLabel: String {
            switch self {
            case .appleScript: "Script"
            case .shell: "Command"
            }
        }

        /// The binding `source` saves as.
        func action(_ source: String) -> ButtonAction {
            switch self {
            case .appleScript: .appleScript(source)
            case .shell: .run(source)
            }
        }
    }

    static let title = "Run Script"
    static let appleScriptCaption = "macOS asks before a script controls another app. Output isn't shown."
    static let shellCaption = "Runs as your user account. Output isn't shown."
    static let tooLong = "Use \(PureMouseKit.Action.scriptLimit) characters or fewer."

    let request: SheetRequest
    let save: (ButtonAction) -> Void
    var dismiss = CloseEditor()  // internal: a private one makes the memberwise init private
    @State private var language = Language.appleScript
    @State private var source = ""

    /// What Save writes: the script without the spaces and line breaks around it.
    static func trimmed(_ source: String) -> String { source.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Whether `source` can be saved in `language`: something to run, and an AppleScript within the
    /// cap Kit enforces (a shell command has none).
    static func isValid(_ source: String, in language: Language) -> Bool {
        !trimmed(source).isEmpty && !isTooLong(source, in: language)
    }

    static func isTooLong(_ source: String, in language: Language) -> Bool {
        language == .appleScript && trimmed(source).count > PureMouseKit.Action.scriptLimit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title).font(.headline)
                Text(request.target.subtitle).foregroundStyle(.secondary)
            }
            Picker("Language", selection: $language) {
                ForEach(Language.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            TextField(language.prompt, text: $source, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .lineLimit(3...8)
                .accessibilityLabel(language.fieldLabel)
            if Self.isTooLong(source, in: language) {
                Label {
                    Text(Self.tooLong)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(language.caption)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(language.action(Self.trimmed(source)))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!Self.isValid(source, in: language))
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            language = Language(request.current) ?? .appleScript
            source = request.initial
        }
    }
}

/// Edits which item a Menu Item action chooses, typed as one line with `>` between the titles
/// (`MenuPath`), as Apple writes a menu path. There is no menu browser: listing another app's menus
/// would need Settings to have Accessibility as well (docs/adr/0009-settings-helper-app.md). Save
/// writes each title trimmed, and a path saved as it opened keeps its titles exactly as written.
struct MenuItemSheet: View {
    static let title = "Menu Item"
    static let prompt = "Format > Font > Bold"
    static let caption = "Chooses this item in the app you're using. Put > between a menu and the item in it."
    static let tooFew = "Enter a menu, then > and the item in it."
    static let blank = "Enter a name on both sides of each >."
    static let tooMany = "Use \(MenuPath.depthRange.upperBound) names or fewer."
    static let tooLong = "Use \(MenuPath.titleRange.upperBound) characters or fewer for each name."

    let request: SheetRequest
    let save: ([String]) -> Void
    var dismiss = CloseEditor()  // internal: a private one makes the memberwise init private
    @State private var text = ""

    /// The titles Save writes for `text`: the opened binding's own while the line still reads as it
    /// opened, so a title with spaces around it, or a `>` in it, is kept; else the line's titles.
    static func path(for text: String, opened: ButtonAction) -> [String] {
        if case .menuItem(let path) = opened, text == MenuPath.text(path) { return path }
        return MenuPath.parse(text)
    }

    static func isValid(_ text: String, opened: ButtonAction) -> Bool {
        MenuPath.problem(in: path(for: text, opened: opened)) == nil
    }

    /// What is wrong with `text`, in words, or nil when it can be saved or nothing is typed yet.
    static func problem(_ text: String, opened: ButtonAction) -> String? {
        switch MenuPath.problem(in: path(for: text, opened: opened)) {
        case nil, .tooFew(0): nil
        case .tooFew: tooFew
        case .blank: blank
        case .tooMany: tooMany
        case .tooLong: tooLong
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title).font(.headline)
                Text(request.target.subtitle).foregroundStyle(.secondary)
            }
            TextField(Self.prompt, text: $text)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Menu and item")
            if let problem = Self.problem(text, opened: request.current) {
                Label {
                    Text(problem)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(Self.caption)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(Self.path(for: text, opened: request.current))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!Self.isValid(text, opened: request.current))
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { text = request.initial }
    }
}

/// Edits what an Open action opens: an app, a file or folder, or a web address (`OpenTarget`).
/// Choose… picks an app, file or folder in the standard open panel; an address is typed.
struct OpenSheet: View {
    static let title = "Open"
    static let prompt = "com.apple.Notes, ~/Documents or https://…"
    static let caption = "An app, file, folder or web address. Choose an app to open it wherever it's installed."
    static let invalid = "Enter an app's bundle ID, a path that starts with / or ~, or a web address."

    let request: SheetRequest
    let save: (String) -> Void
    var dismiss = CloseEditor()  // internal: a private one makes the memberwise init private
    @State private var spec = ""

    private var trimmed: String { spec.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isValid: Bool { OpenTarget(trimmed) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title).font(.headline)
                Text(request.target.subtitle).foregroundStyle(.secondary)
            }
            HStack {
                TextField(Self.prompt, text: $spec)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("App, file, folder or web address")
                Button("Choose…") { choose() }
                    .accessibilityLabel("Choose an app, file or folder")
            }
            if trimmed.isEmpty || isValid {
                Text(Self.caption)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label {
                    Text(Self.invalid)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(trimmed)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { spec = request.initial }
    }

    /// The open panel, as a window of its own: a sheet never opens from a sheet
    /// (docs/ui-design.md, Disclosure).
    private func choose() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose an app, file or folder to open."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        spec = Self.spec(for: url)
    }

    /// An app by its bundle ID, so it opens wherever it is installed later; anything else by its
    /// path, with `~` for the home folder.
    static func spec(for url: URL) -> String {
        if url.pathExtension == "app", let id = Bundle(url: url)?.bundleIdentifier, OpenTarget(id) != nil { return id }
        return Format.tildePath(url.path)
    }
}

/// Edits which Shortcut a Run Shortcut action runs. Choose lists the person's Shortcuts
/// (`ShortcutsLibrary`), read when the sheet opens; a name can also be typed.
struct RunShortcutSheet: View {
    static let title = "Run Shortcut"
    static let prompt = "Shortcut name"
    static let caption = "Runs the Shortcut with this name, as the Shortcuts app shows it."
    static let missing = "None of your Shortcuts has this name."

    let request: SheetRequest
    let save: (String) -> Void
    var dismiss = CloseEditor()  // internal: a private one makes the memberwise init private
    @State private var name = ""
    /// The person's Shortcuts; nil until `shortcuts list` answers.
    @State private var library: [String]?

    private var isValid: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title).font(.headline)
                Text(request.target.subtitle).foregroundStyle(.secondary)
            }
            HStack {
                TextField(Self.prompt, text: $name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Shortcut name")
                Menu("Choose") {
                    if let library, !library.isEmpty {
                        ForEach(library, id: \.self) { shortcut in
                            Button(shortcut) { name = shortcut }
                        }
                    } else {
                        Text(library == nil ? "Loading…" : "No Shortcuts")
                    }
                }
                .fixedSize()
                .accessibilityLabel("Choose a Shortcut")
            }
            if Self.isMissing(name, from: library) {
                Label {
                    Text(Self.missing)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(Self.caption)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(name)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { name = request.initial }
        .task { library = await ShortcutsLibrary.names() }
    }

    /// Whether to warn that `name` is not one of the person's Shortcuts. Not before the list has
    /// loaded, nor when it came back empty (the tool missing or failing), so a typed name can
    /// still be saved for a Shortcut that is yet to sync.
    static func isMissing(_ name: String, from library: [String]?) -> Bool {
        guard let library, !library.isEmpty, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return !library.contains(name)
    }
}

/// Edits the text an Insert Text action types. Line breaks are part of it; it is kept as written.
struct InsertTextSheet: View {
    static let title = "Insert Text"
    static let prompt = "Text to type"
    static let caption = "Types this text where you're typing, line breaks included."
    static let tooLong = "Use \(PureMouseKit.Action.textLimit) characters or fewer."

    let request: SheetRequest
    let save: (String) -> Void
    var dismiss = CloseEditor()  // internal: a private one makes the memberwise init private
    @State private var text = ""

    /// Whether `text` can be saved: something to type, within the cap Kit enforces.
    static func isValid(_ text: String) -> Bool { !text.isEmpty && !isTooLong(text) }

    static func isTooLong(_ text: String) -> Bool { text.count > PureMouseKit.Action.textLimit }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title).font(.headline)
                Text(request.target.subtitle).foregroundStyle(.secondary)
            }
            TextField(Self.prompt, text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...8)
                .accessibilityLabel("Text")
            if Self.isTooLong(text) {
                Label {
                    Text(Self.tooLong)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(Self.caption)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(text)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!Self.isValid(text))
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { text = request.initial }
    }
}

/// Edits a Sequence: its steps in order, each an action or a wait, and an optional name its row
/// shows. A step's action comes from the action picker; one with an editor of its own (Keyboard
/// Shortcut…, Run Script…) swaps this sheet's content for that editor, whose Save and Cancel come
/// back to the steps, so no second sheet opens (docs/ui-design.md, Disclosure). Every change is
/// held until Save.
struct SequenceSheet: View {
    static let title = "Sequence"
    static let caption = "Runs the steps in order, for 10 seconds at most."
    static let namePrompt = "Name, such as Copy to Notes"
    static let empty = "Add a step."
    static let unchosen = "Choose an action for each step."
    static let switchNotLast = "Switch to Computer can only be the last step."
    static let nameTooLong = "Use \(ActionSequence.labelLimit) characters or fewer for the name."
    static let full = "Up to \(ActionSequence.stepRange.upperBound) steps."
    /// The waits the pop-up offers, in milliseconds; a hand-written one is added to them.
    static let waits = [100, 200, 300, 500, 1000, 1500, 2000]
    static let newWait = 200

    /// A step whose action's editor stands in for the steps.
    private struct StepEditor {
        let index: Int
        let request: SheetRequest
    }

    let request: SheetRequest
    let save: (ButtonAction) -> Void
    var dismiss = CloseEditor()  // internal: a private one makes the memberwise init private
    @Environment(AppModel.self) private var model
    @State private var steps: [SequenceStep] = []
    @State private var name = ""
    @State private var loaded = false
    /// The step whose action picker is open.
    @State private var picking: Int?
    @State private var editing: StepEditor?

    /// The steps `action` holds, or one step to choose for a new sequence.
    static func steps(of action: ButtonAction) -> [SequenceStep] {
        if case .sequence(let steps, _) = action, !steps.isEmpty { return steps }
        return [.action(.standard)]
    }

    /// What keeps `steps` and `name` from being saved, in words, or nil when they can be.
    static func problem(_ steps: [SequenceStep], name: String) -> String? {
        if steps.isEmpty { return empty }
        for step in steps {
            if case .action(let action) = step, action == .standard || action == .named("none") { return unchosen }
        }
        for step in steps.dropLast() {
            if case .action(.switchComputer) = step { return switchNotLast }
        }
        if trimmed(name).count > ActionSequence.labelLimit { return nameTooLong }
        return nil
    }

    /// The problem the sheet shows under the steps: a step still to choose, or none at all, only
    /// keeps Save dimmed, since a new sequence starts that way.
    static func shownProblem(_ steps: [SequenceStep], name: String) -> String? {
        let problem = problem(steps, name: name)
        return problem == empty || problem == unchosen ? nil : problem
    }

    static func trimmed(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The binding Save writes: the steps, and the name trimmed, or none.
    static func action(_ steps: [SequenceStep], name: String) -> ButtonAction {
        let name = trimmed(name)
        return .sequence(steps, label: name.isEmpty ? nil : name)
    }

    /// The wait pop-up's choices: `waits`, and `ms` among them when it is not one.
    static func waitChoices(including ms: Int) -> [Int] {
        waits.contains(ms) ? waits : (waits + [ms]).sorted()
    }

    /// "Step 2": the row's label, and the name VoiceOver gives its controls.
    static func stepName(_ index: Int) -> String { "Step \(index + 1)" }

    /// What a step's editor says it is for: "For step 2 of this sequence in Safari."
    static func target(ofStep index: Int, in target: BindingTarget) -> BindingTarget {
        BindingTarget(button: target.button, direction: target.direction, app: target.app,
                      label: "step \(index + 1) of this sequence", appName: target.appName)
    }

    var body: some View {
        if let editing {
            ActionEditor(request: editing.request) { action, _ in
                if steps.indices.contains(editing.index) { steps[editing.index] = .action(action) }
            }
            .environment(\.closeEditor, { self.editing = nil })
        } else {
            stepsView
        }
    }

    private var stepsView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title).font(.headline)
                Text(request.target.subtitle).foregroundStyle(.secondary)
            }
            GroupBox {
                VStack(spacing: 0) {
                    ForEach(steps.indices, id: \.self) { index in
                        if index > 0 { Divider() }
                        row(index)
                    }
                }
            }
            HStack {
                addMenu
                if steps.count >= ActionSequence.stepRange.upperBound {
                    Text(Self.full).foregroundStyle(.secondary)
                }
            }
            TextField(Self.namePrompt, text: $name)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Name")
            if let problem = Self.shownProblem(steps, name: name) {
                Label {
                    Text(problem)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(Self.caption)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(Self.action(steps, name: name))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(Self.problem(steps, name: name) != nil)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            // Once: coming back from a step's editor appears again, with the edits to keep.
            guard !loaded else { return }
            loaded = true
            steps = Self.steps(of: request.current)
            name = request.initial
        }
    }

    /// A step: its label, its action's pop-up or its wait, and a menu that moves or removes it.
    private func row(_ index: Int) -> some View {
        HStack {
            Text(Self.stepName(index))
            Spacer()
            switch steps[index] {
            case .action(let action):
                ActionButton(action: action, allowsDefault: false, allowsGesture: false,
                             isPresented: Binding(get: { picking == index }, set: { picking = $0 ? index : nil }),
                             choose: { entry in choose(entry, at: index) },
                             accessibilityName: Self.stepName(index),
                             scope: request.target.app == nil ? model.scope : .global,
                             row: .step(index, of: steps.count),
                             app: request.target.app)
            case .wait(let ms):
                Picker(Self.stepName(index), selection: Binding(get: { ms }, set: { steps[index] = .wait($0) })) {
                    ForEach(Self.waitChoices(including: ms), id: \.self) { Text(SequenceStep.waitLabel($0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Menu {
                stepCommands(index)
            } label: {
                Image(systemName: "ellipsis.circle").padding(3).contentShape(Rectangle())
            }
            // A borderless menu ignores its label's padding and leaves a 15 pt target.
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Options for \(Self.stepName(index))")
            .help("Moves or removes this step")
        }
        .padding(.vertical, 4)
        .contextMenu { stepCommands(index) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Move Up") { move(index, by: -1) }
        .accessibilityAction(named: "Move Down") { move(index, by: 1) }
        .accessibilityAction(named: "Remove Step") { remove(index) }
    }

    @ViewBuilder private func stepCommands(_ index: Int) -> some View {
        Button("Move Up") { move(index, by: -1) }
            .disabled(index == 0)
        Button("Move Down") { move(index, by: 1) }
            .disabled(index == steps.count - 1)
        Divider()
        Button("Remove Step") { remove(index) }
    }

    /// Add Step: an action, whose picker then opens, or a wait.
    private var addMenu: some View {
        Menu {
            Button("Action") {
                steps.append(.action(.standard))
                let index = steps.count - 1
                DispatchQueue.main.async { picking = index }
            }
            Button("Wait") { steps.append(.wait(Self.newWait)) }
        } label: {
            Image(systemName: "plus.circle").font(.title3).padding(3).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(steps.count >= ActionSequence.stepRange.upperBound)
        .accessibilityLabel("Add Step")
        .help("Adds an action or a wait at the end")
    }

    private func choose(_ entry: PickerEntry, at index: Int) {
        guard steps.indices.contains(index) else { return }
        switch entry.kind {
        case .set(let action):
            steps[index] = .action(action)
        case .editor(let kind):
            var current = ButtonAction.standard
            if case .action(let action) = steps[index] { current = action }
            let step = SheetRequest(kind: kind, target: Self.target(ofStep: index, in: request.target), current: current)
            // Once the popover has closed.
            DispatchQueue.main.async { editing = StepEditor(index: index, request: step) }
        case .gesture, .holdAndScroll, .trigger:
            break  // never offered for a step
        }
    }

    private func move(_ index: Int, by offset: Int) {
        let destination = index + offset
        guard steps.indices.contains(index), steps.indices.contains(destination) else { return }
        steps.swapAt(index, destination)
    }

    private func remove(_ index: Int) {
        guard steps.indices.contains(index) else { return }
        steps.remove(at: index)
    }
}
