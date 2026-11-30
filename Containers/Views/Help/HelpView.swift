//
//  HelpView.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/29.
//

import AppKit
import SwiftUI
import WebKit

/// The documentation the app bundles, a copy of the website's, laid out as Xcode's documentation window: the topics
/// in a sidebar, and the selected article beside it.
struct HelpView: View {
    @State private var page = HelpView.makePage()
    @State private var contents: HelpContents?
    @State private var selection: String?
    @State private var query = ""
    @State private var loadError: (any Error)?

    var body: some View {
        NavigationSplitView {
            HelpSidebar(contents: contents, query: query, selection: $selection)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
        } detail: {
            detail
        }
        .searchable(text: $query, placement: .toolbarPrincipal, prompt: "Search documentation")
        // Named for the Window menu and VoiceOver, but not shown, as in Xcode's documentation window.
        .navigationTitle("Containers Help")
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("Back", systemImage: "chevron.left", action: goBack)
                    .help("Go back")
                    .disabled(page.backForwardList.backList.isEmpty)

                Button("Forward", systemImage: "chevron.right", action: goForward)
                    .help("Go forward")
                    .disabled(page.backForwardList.forwardList.isEmpty)
            }

            ToolbarItem(placement: .primaryAction) {
                // The page on the website, as the bundled copy's address means nothing outside the app.
                if let url = page.url {
                    ShareLink(item: Self.websiteURL.appending(path: url.path(percentEncoded: false)))
                        .help("Share this page")
                }
            }
        }
        .frame(minWidth: 760, minHeight: 480)
        .task {
            if contents == nil {
                load()
            }
        }
        // Links in an article move the selection, so the sidebar follows the page.
        .onChange(of: page.url) {
            guard let url = page.url, contents?.contains(path: Self.topicPath(of: url)) == true else { return }

            selection = Self.topicPath(of: url)
        }
        .onChange(of: selection) {
            guard let selection, selection != page.url.map(Self.topicPath(of:)) else { return }

            follow(page.load(Self.siteURL.appending(path: selection)))
        }
    }

    @ViewBuilder
    private var detail: some View {
        if loadError != nil {
            ContentUnavailableView {
                Label("Help Unavailable", systemImage: "questionmark.book")
            } description: {
                Text("Containers couldn’t open its documentation. Reinstall Containers, then try again.")
            }
        } else {
            WebView(page)
                .webViewBackForwardNavigationGestures(.enabled)
                .webViewMagnificationGestures(.enabled)
        }
    }

    // MARK: Loading

    // Literal URLs, which always parse.
    nonisolated static let siteURL = URL(string: "\(HelpSchemeHandler.scheme)://help") ?? URL(fileURLWithPath: "/")
    nonisolated static let websiteURL = URL(string: "https://try-containers.github.io") ?? URL(fileURLWithPath: "/")

    /// The documentation's folder, which `scripts/update-help.sh` copies from the website.
    private static let bundleURL = Bundle.main.url(forResource: "Help", withExtension: "bundle")

    /// The documentation hides its own navigation and footer, and follows the app's appearance rather than its own
    /// setting, when the user agent names the app's help.
    private static func makePage() -> WebPage {
        var configuration = WebPage.Configuration()
        configuration.applicationNameForUserAgent = "ContainersHelp"

        if let bundleURL, let scheme = URLScheme(HelpSchemeHandler.scheme) {
            configuration.urlSchemeHandlers[scheme] = HelpSchemeHandler(root: bundleURL)
        }

        return WebPage(configuration: configuration, navigationDecider: HelpNavigationDecider())
    }

    /// The table of contents first, then its overview page.
    private func load() {
        loadError = nil

        do {
            guard let bundleURL = Self.bundleURL else { throw CocoaError(.fileNoSuchFile) }

            let contents = try HelpContents(indexData: Data(contentsOf: bundleURL.appending(path: "index/index.json")))

            self.contents = contents

            // The selection follows once the page loads: set now, it would reach the sidebar before its rows do,
            // and the sidebar would clear it.
            if let path = contents.overview.path {
                follow(page.load(Self.siteURL.appending(path: path)))
            }
        } catch {
            loadError = error
        }
    }

    // DocC moves between articles in the page's own history, without loading, so the page steps through it, as a
    // browser's Back and Forward buttons do. Loading a back-forward list item doesn't restore those entries.
    private func goBack() {
        Task { _ = try? await page.callJavaScript("history.back()") }
    }

    private func goForward() {
        Task { _ = try? await page.callJavaScript("history.forward()") }
    }

    /// Waits for a navigation to finish, and shows that help is unavailable if it fails.
    private func follow(_ navigation: some AsyncSequence<WebPage.NavigationEvent, any Error>) {
        Task {
            do {
                for try await _ in navigation {}
            } catch {
                loadError = error
            }
        }
    }

    /// The index's form of a page's path: lowercase, without a trailing slash or fragment.
    private static func topicPath(of url: URL) -> String {
        var path = url.path(percentEncoded: false).lowercased()

        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }

        return path
    }
}

/// Keeps the help window on the bundled documentation, and opens web links, such as to GitHub, in the default browser.
private struct HelpNavigationDecider: WebPage.NavigationDeciding {
    func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        // The documentation also loads `about:blank`, which no app opens, so only web pages leave the window.
        guard let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased()) else {
            return .allow
        }

        NSWorkspace.shared.open(url)
        return .cancel
    }
}

#Preview {
    HelpView()
        .frame(width: 1100, height: 760)
}
