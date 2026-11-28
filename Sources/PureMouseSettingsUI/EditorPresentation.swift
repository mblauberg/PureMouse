import PureMouseAppSupport
import SwiftUI

extension View {
    /// Hosts the action editor `request` asks for as a sheet over this view. The
    /// editors are sheets wherever they open from, an app's page included (docs/ui-design.md,
    /// Disclosure).
    func actionEditorSheet(_ request: Binding<SheetRequest?>,
                           save: @escaping (ButtonAction, BindingTarget) -> Void) -> some View {
        sheet(item: request) { ActionEditor(request: $0, save: save) }
    }
}

/// The editor a request names, saving what it records as the target's action: a sheet of its own,
/// or the content of the Sequence sheet while a step is edited (`SequenceSheet`).
struct ActionEditor: View {
    let request: SheetRequest
    let save: (ButtonAction, BindingTarget) -> Void

    var body: some View {
        switch request.kind {
        case .shortcut: ShortcutSheet(request: request) { save(.keys($0), request.target) }
        case .script: ScriptSheet(request: request) { save($0, request.target) }
        case .open: OpenSheet(request: request) { save(.open($0), request.target) }
        case .runShortcut: RunShortcutSheet(request: request) { save(.runShortcut($0), request.target) }
        case .menuItem: MenuItemSheet(request: request) { save(.menuItem($0), request.target) }
        case .insertText: InsertTextSheet(request: request) { save(.insertText($0), request.target) }
        case .sequence: SequenceSheet(request: request) { save($0, request.target) }
        }
    }
}
