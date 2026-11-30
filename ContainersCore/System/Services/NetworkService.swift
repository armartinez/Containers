//
//  NetworkService.swift
//  Containers
//
//  The networks containers attach to, as the system's folder keeps them.
//
//  Created by Axel Martinez on 2026/11/05.
//

import ContainerizationError
import ContainerizationExtras
import Foundation
import Logging

/// The networks kept in the system's folder, which containers attach to.
///
/// The interfaces containers get on them are ``ContainerService``'s, as they change with each container's state.
struct NetworkService {
    let appRoot: URL
    let log: Logger

    /// Every network, sorted by name, with the built-in one stored the first time it's asked for.
    func list() async throws -> [NetworkConfiguration] {
        var networks = try await store().list()

        if !networks.contains(where: { $0.name == NetworkConfiguration.defaultName }) {
            let builtin = try NetworkConfiguration.builtin(subnet: DefaultsStore.configuration.subnet.flatMap { try? CIDRv4($0) })

            try await store().create(builtin)
            networks.append(builtin)
        }

        return networks.sorted { $0.name < $1.name }
    }

    func create(_ configuration: NetworkConfiguration) async throws {
        let networks = try await list()

        guard !networks.contains(where: { $0.name == configuration.name }) else {
            throw ContainerizationError(.exists, message: "network \(configuration.name) already exists")
        }

        if let subnet = configuration.ipv4Subnet,
            let overlap = networks.first(where: { other in
                other.ipv4Subnet.map { $0.lower.value <= subnet.upper.value && subnet.lower.value <= $0.upper.value } ?? false
            })
        {
            throw ContainerizationError(.exists, message: "IPv4 subnet \(subnet) overlaps network \(overlap.name)")
        }

        try await store().create(configuration)
    }

    /// Deletes a network, unless it's the built-in one or a container uses it.
    ///
    /// - Parameters:
    ///   - name: The network to delete.
    ///   - containerIDs: The containers configured to attach to the network, running or not.
    /// - Throws: An error if the network doesn't exist, is the built-in one, or a container uses it.
    func delete(named name: String, inUseBy containerIDs: [String]) async throws {
        guard let network = try await list().first(where: { $0.name == name }) else {
            throw ContainerizationError(.notFound, message: "network \(name) not found")
        }

        guard !network.isBuiltin else {
            throw ContainerizationError(.invalidArgument, message: "cannot delete builtin network: \(name)")
        }

        guard containerIDs.isEmpty else {
            let names = containerIDs.sorted().joined(separator: ", ")
            throw ContainerizationError(.invalidState, message: "cannot delete network \(name) used by containers: \(names)")
        }

        try await store().delete(name)
    }

    /// The networks kept in the system's folder, whose directory is made the first time it's needed.
    private func store() throws -> FilesystemEntityStore<NetworkConfiguration> {
        try FilesystemEntityStore(path: appRoot.appendingPathComponent("networks"), type: "networks", log: log)
    }
}
