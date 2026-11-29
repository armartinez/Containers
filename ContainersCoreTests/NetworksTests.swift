//
//  NetworksTests.swift
//  ContainersCoreTests
//
//  Created by Axel Martinez on 2026/10/31.
//

import Containerization
import ContainerizationError
import ContainerizationExtras
import ContainerizationOCI
import Foundation
import Logging
import Testing

@testable import ContainersCore

@Suite("Networks")
struct NetworksTests {
    /// The built-in network, as it's stored.
    private static let storedDefaultNetwork = """
        {"plugin":"container-network-vmnet","mode":"nat","labels":{"com.apple.container.resource.role":"builtin"},\
        "name":"default","creationDate":815058191.631105,"options":{}}
        """

    private func makeService(in directory: TemporaryDirectory) -> NetworkService {
        NetworkService(appRoot: directory.url, log: Logger(label: "tests.networks"))
    }

    @Test("Reads the built-in network, and writes it back with the same keys")
    func readsAndWritesNetwork() throws {
        let network = try JSONDecoder().decode(NetworkConfiguration.self, from: Data(Self.storedDefaultNetwork.utf8))

        #expect(network.name == "default")
        #expect(network.mode == .nat)
        #expect(network.isBuiltin)
        #expect(network.ipv4Subnet == nil)

        let encoded = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(network)) as? [String: Any]
        let original = try JSONSerialization.jsonObject(with: Data(Self.storedDefaultNetwork.utf8)) as? [String: Any]

        #expect(encoded.map { Set($0.keys) } == original.map { Set($0.keys) })
    }

    @Test("Makes the built-in network when the folder has none")
    func makesBuiltinNetwork() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let service = makeService(in: directory)

        #expect(try await service.list().map(\.name) == ["default"])
        #expect(FileManager.default.fileExists(atPath: directory.appending("networks/default/entity.json").path))
    }

    @Test("Refuses a taken name, an overlapping subnet, an invalid name, and deleting the built-in network or one in use")
    func refusesInvalidNetworks() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let service = makeService(in: directory)

        try await service.create(try NetworkConfiguration(name: "backend", ipv4Subnet: try CIDRv4("192.168.100.0/24")))

        #expect(try await service.list().map(\.name) == ["backend", "default"])

        await #expect(throws: ContainerizationError.self) {
            try await service.create(try NetworkConfiguration(name: "backend"))
        }
        await #expect(throws: ContainerizationError.self) {
            try await service.create(try NetworkConfiguration(name: "other", ipv4Subnet: try CIDRv4("192.168.100.128/25")))
        }
        #expect(throws: ContainerizationError.self) {
            try NetworkConfiguration(name: "Not Valid")
        }
        await #expect(throws: ContainerizationError.self) {
            try await service.delete(named: "default", inUseBy: [])
        }
        await #expect(throws: ContainerizationError.self) {
            try await service.delete(named: "backend", inUseBy: ["web"])
        }

        try await service.delete(named: "backend", inUseBy: [])

        #expect(try await service.list().map(\.name) == ["default"])
    }

    @Test(
        "Accepts a private subnet with room for a container, with host bits kept as written",
        arguments: ["192.168.100.0/24", "10.0.0.0/8", "172.16.4.0/22", "192.168.2.0/30", "192.168.2.100/24"]
    )
    func acceptsSubnet(_ text: String) throws {
        #expect(try NetworkConfiguration.ipv4Subnet(parsing: text).description == text)
    }

    @Test(
        "Refuses a subnet vmnet can't make a network on",
        arguments: [
            "192.168.2.100/4",  // Reaches past the private blocks, over the Mac's own network.
            "8.8.8.0/24",  // Isn't private.
            "172.32.0.0/16",  // Lies just past 172.16.0.0/12.
            "192.168.2.0/31",  // Leaves no address for a container.
            "192.168.2.0",  // Has no prefix.
        ]
    )
    func refusesSubnet(_ text: String) {
        #expect(throws: (any Error).self) {
            try NetworkConfiguration.ipv4Subnet(parsing: text)
        }
    }
}
