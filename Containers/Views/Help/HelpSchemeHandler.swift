//
//  HelpSchemeHandler.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/29.
//

import Foundation
import UniformTypeIdentifiers
import WebKit

/// Serves the documentation the app bundles, a copy of the website's, under its own scheme, as a web server would:
/// a page's path is a folder holding its `index.html`.
nonisolated struct HelpSchemeHandler: URLSchemeHandler {
    static let scheme = "containers-help"

    /// The documentation's folder in the app bundle.
    let root: URL

    func reply(for request: URLRequest) -> AsyncThrowingStream<URLSchemeTaskResult, any Error> {
        AsyncThrowingStream { continuation in
            guard let url = request.url else {
                continuation.finish(throwing: URLError(.badURL))
                return
            }

            // DocC's renderer treats a page's data as loaded only with a successful HTTP status, so the reply is an
            // HTTP one, and a file that isn't there is a 404 it shows as a missing page.
            let file = self.file(for: url)
            let data = file.flatMap { try? Data(contentsOf: $0) }
            let mimeType = file.flatMap { UTType(filenameExtension: $0.pathExtension)?.preferredMIMEType } ?? "text/plain"
            let response = HTTPURLResponse(
                url: url,
                statusCode: data == nil ? 404 : 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": mimeType, "Content-Length": "\(data?.count ?? 0)"]
            )

            if let response {
                continuation.yield(.response(response))
            }

            continuation.yield(.data(data ?? Data()))
            continuation.finish()
        }
    }

    /// The bundled file a URL names, or `nil` if there's none, or the path would leave the documentation's folder.
    private func file(for url: URL) -> URL? {
        let root = root.standardizedFileURL
        var file = root.appending(path: url.path(percentEncoded: false)).standardizedFileURL

        guard file.path(percentEncoded: false).hasPrefix(root.path(percentEncoded: false)) else { return nil }

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false), isDirectory: &isDirectory), isDirectory.boolValue {
            file.append(path: "index.html")
        }

        return FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) ? file : nil
    }
}
