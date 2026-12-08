import AppKit
import SwiftUI

/// Panneau sans bordure, attaché à la fenêtre principale, qui peut devenir fenêtre clé (saisie clavier).
final class CommandPalettePanel: NSPanel {
    var onResignKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    /// Échap ferme même si aucune vue n'a traité la touche.
    override func cancelOperation(_ sender: Any?) {
        onResignKey?()
    }
}

/// Affiche la palette ⌘K au-dessus de la fenêtre, à la manière de Spotlight.
@MainActor
final class CommandPalettePanelController {
    private var panel: CommandPalettePanel?
    private weak var parent: NSWindow?

    private let size = CGSize(width: 600, height: 480)

    var isVisible: Bool { panel != nil }

    func show<Content: View>(over window: NSWindow?, router: AppRouter, @ViewBuilder content: () -> Content) {
        // Fenêtre pas encore prête (lancement) : la palette s'ouvrira quand elle sera résolue.
        guard let window = window ?? NSApp.keyWindow ?? NSApp.mainWindow else { return }
        hide()

        let panel = CommandPalettePanel(contentRect: CGRect(origin: .zero, size: size),
                                        styleMask: [.borderless, .fullSizeContentView],
                                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow

        let hosting = NSHostingView(rootView: content()
            .frame(width: size.width, height: size.height, alignment: .top))
        hosting.sizingOptions = []
        panel.contentView = hosting

        let frame = window.frame
        let origin = CGPoint(x: frame.midX - size.width / 2,
                             y: frame.maxY - 96 - size.height)
        panel.setFrameOrigin(origin)
        panel.onResignKey = { [weak router] in
            Task { @MainActor in router?.isCommandPalettePresented = false }
        }

        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
        parent = window
    }

    func hide() {
        guard let panel else { return }
        panel.onResignKey = nil
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        self.panel = nil
        parent?.makeKey()
    }
}

/// Récupère la `NSWindow` qui héberge une vue SwiftUI, dès que la vue y est insérée.
struct WindowAccessor: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowObservingView {
        let view = WindowObservingView()
        view.onWindowChange = onResolve
        return view
    }

    func updateNSView(_ view: WindowObservingView, context: Context) {
        view.onWindowChange = onResolve
    }
}

final class WindowObservingView: NSView {
    var onWindowChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let window = self.window
        DispatchQueue.main.async { [weak self] in self?.onWindowChange?(window) }
    }
}
