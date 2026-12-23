#if os(macOS)
import AppKit
import SwiftUI

/// Closes a read-only sheet when its parent window is clicked. AppKit sheets otherwise swallow
/// those clicks. Use only where closing cannot lose unsaved input.
struct SheetOutsideClickHandler: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.action = action }
    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stop() }

    final class MonitorView: NSView {
        var action: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self, let sheet = self.window, let parent = sheet.sheetParent,
                      event.window === parent, sheet.attachedSheet == nil,
                      // The parent also receives clicks that land inside the sheet's own frame.
                      !sheet.frame.contains(NSEvent.mouseLocation) else { return event }
                self.action?()
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
#endif
