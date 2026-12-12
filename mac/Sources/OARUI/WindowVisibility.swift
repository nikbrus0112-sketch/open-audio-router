import AppKit
import SwiftUI

/// Reports whether the hosting window is on screen (the MenuBarExtra panel opens and
/// closes by ordering its window in and out).
public struct WindowVisibility: NSViewRepresentable {
    public init(_ changed: @escaping (NSWindow?, Bool) -> Void) { self.changed = changed }
    let changed: (NSWindow?, Bool) -> Void

    public func makeNSView(context: Context) -> Watcher { Watcher(changed) }
    public func updateNSView(_ v: Watcher, context: Context) {}

    public final class Watcher: NSView {
        let changed: (NSWindow?, Bool) -> Void
        private var tokens: [NSObjectProtocol] = []
        private var kvo: NSKeyValueObservation?
        init(_ changed: @escaping (NSWindow?, Bool) -> Void) { self.changed = changed; super.init(frame: .zero) }
        public required init?(coder: NSCoder) { fatalError() }
        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }

        override public func viewDidMoveToWindow() {
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            kvo = nil
            guard let w = window else { changed(nil, false); return }
            kvo = w.observe(\.isVisible) { [weak self] w, _ in
                DispatchQueue.main.async { self?.changed(w, w.isVisible) }
            }
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification,
                         NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] n in
                    guard let self, let w = self.window else { return }
                    self.changed(w, n.name != NSWindow.willCloseNotification && w.isVisible)
                })
            }
            changed(w, w.isVisible)
        }
    }
}
