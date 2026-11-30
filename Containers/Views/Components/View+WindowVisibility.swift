//
//  View+WindowVisibility.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/22.
//

import AppKit
import SwiftUI

extension View {
    /// Calls `action` with whether any part of the view's window is visible on screen, when the view
    /// first appears in a window and whenever that changes.
    ///
    /// A window is hidden while it's minimized, its app is hidden, it's on another Space, or other
    /// windows cover it entirely.
    func onWindowVisibilityChange(_ action: @escaping (Bool) -> Void) -> some View {
        background(WindowVisibilityReader(action: action))
    }
}

private struct WindowVisibilityReader: NSViewRepresentable {
    let action: (Bool) -> Void

    func makeNSView(context: Context) -> ReaderView {
        ReaderView(action: action)
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {
        nsView.action = action
    }

    /// Follows the window on `viewDidMoveToWindow`, which runs once the view has a window, and again
    /// without one when the view leaves it.
    final class ReaderView: NSView {
        var action: (Bool) -> Void
        private var observer: (any NSObjectProtocol)?

        init(action: @escaping (Bool) -> Void) {
            self.action = action
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) unavailable")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()

            if let observer {
                NotificationCenter.default.removeObserver(observer)
                self.observer = nil
            }

            guard let window else {
                report(isVisible: false)
                return
            }

            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window else { return }

                    self.report(isVisible: window.occlusionState.contains(.visible))
                }
            }

            report(isVisible: window.occlusionState.contains(.visible))
        }

        /// Reported after the current update: the window can change while SwiftUI updates its views,
        /// which mustn't change their state.
        private func report(isVisible: Bool) {
            DispatchQueue.main.async { [weak self] in
                self?.action(isVisible)
            }
        }
    }
}
