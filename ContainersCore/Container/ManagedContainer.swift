//
//  ManagedContainer.swift
//  Containers
//

import ContainerizationOCI
import Foundation

/// A container, with what it was configured as and what it is doing now.
public struct ManagedContainer: ManagedResource, Codable {
    public let configuration: ContainerConfiguration
    public let status: ContainerStatus

    public var id: String { configuration.id }
    /// Containers have no name of their own: they're known by their id.
    public var name: String { configuration.id }
    public var creationDate: Date { configuration.creationDate }
    /// Empty where any of the configuration's labels isn't valid.
    public var labels: ResourceLabels { (try? ResourceLabels(configuration.labels)) ?? ResourceLabels() }
    public var platform: Platform { configuration.platform }

    /// The names of the volumes the container mounts.
    public var volumeNames: [String] {
        configuration.mounts.compactMap(\.volumeName)
    }

    public init(configuration: ContainerConfiguration, status: ContainerStatus) {
        self.configuration = configuration
        self.status = status
    }

    public init(_ snapshot: ContainerSnapshot) {
        self.configuration = snapshot.configuration
        self.status = ContainerStatus(
            state: snapshot.status,
            networks: snapshot.networks,
            startedDate: snapshot.startedDate
        )
    }
}

// Coded with the id alongside, so a container can be read back in the same shape.
extension ManagedContainer {
    enum CodingKeys: String, CodingKey {
        case id
        case configuration
        case status
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(id, forKey: .id)
        try container.encode(configuration, forKey: .configuration)
        try container.encode(status, forKey: .status)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.configuration = try container.decode(ContainerConfiguration.self, forKey: .configuration)
        self.status = try container.decode(ContainerStatus.self, forKey: .status)
    }
}
