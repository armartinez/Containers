//
//  ContainerSystem+AppRoot.swift
//  Containers
//
//  Which folders the container system can keep its data in.
//
//  Created by Axel Martinez on 2026/11/23.
//

import Darwin
import Foundation

extension ContainerSystem {
    /// Why the container system can't keep its data in a folder.
    public enum AppRootError: LocalizedError, Equatable {
        /// The folder is, or lies inside, one where Apple's container CLI keeps its data, which the CLI would
        /// change under the system.
        case containerCLIFolder

        public var errorDescription: String? {
            "This folder is the container CLI’s, so Containers can’t store its data in it."
        }
    }

    /// Whether the container system can keep its data in `folder`.
    ///
    /// A folder that is, or lies inside, the container CLI's default folder can't, nor can a folder the CLI has
    /// started in, as the file its API server writes there tells. The sandbox doesn't let the app read the folders
    /// around the chosen one, so a folder inside one the CLI was started in elsewhere can't be told apart.
    public nonisolated static func canStoreData(in folder: URL) -> Bool {
        folder.withSecurityScopedAccess {
            let resolved = folder.resolvingSymlinksInPath()
            let apiServerPlist = resolved.appending(path: "apiserver/apiserver.plist")

            return !resolved.pathComponents.starts(with: containerCLIFolderComponents)
                && !FileManager.default.fileExists(atPath: apiServerPlist.path(percentEncoded: false))
        }
    }

    /// The container CLI's default folder, in the user's own home rather than the sandbox container that `FileManager` reports.
    private nonisolated static let containerCLIFolderComponents: [String] = {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        let folder = URL(filePath: home, directoryHint: .isDirectory).appending(
            path: "Library/Application Support/com.apple.container",
            directoryHint: .isDirectory
        )

        return folder.resolvingSymlinksInPath().pathComponents
    }()

    func requireOwnFolder(_ appRoot: URL) throws {
        guard !Self.canStoreData(in: appRoot) else { return }

        logger.warning("Not starting over the container CLI's folder")
        startupError = AppRootError.containerCLIFolder

        throw AppRootError.containerCLIFolder
    }
}
