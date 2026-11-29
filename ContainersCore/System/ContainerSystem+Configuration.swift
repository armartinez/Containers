//
//  ContainerSystem+Configuration.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/05.
//

import Foundation

extension ContainerSystem {
    /// The settings in a system folder's `config.toml`, read even while the system is stopped.
    ///
    /// - Parameter appRoot: The folder the system keeps its data in.
    /// - Returns: The settings, with the defaults for what the file leaves out.
    public func configuration(in appRoot: URL) async -> SystemConfiguration {
        await appRoot.withSecurityScopedAccess {
            await SystemConfiguration.load(appRoot: appRoot)
        }
    }

    /// Saves a change to the system's settings in the `config.toml` of its folder.
    ///
    /// - Parameters:
    ///   - appRoot: The folder the system keeps its data in.
    ///   - change: The change to make.
    /// - Throws: An error if the file can't be written.
    public func updateConfiguration(in appRoot: URL, _ change: (inout SystemConfiguration) -> Void) async throws {
        var configuration = await configuration(in: appRoot)
        change(&configuration)

        try appRoot.withSecurityScopedAccess {
            try configuration.write(to: appRoot)
        }

        DefaultsStore.configuration = configuration
    }
}
