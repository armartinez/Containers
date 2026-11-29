//
//  NetworkResource.swift
//  Containers
//

import Foundation

/// A network containers attach to, as it was configured.
///
/// The addresses a network is given once it runs aren't known here, so there's no status alongside the
/// configuration.
public struct NetworkResource: ManagedResource, Codable, Equatable {
    public let configuration: NetworkConfiguration

    public var id: String { configuration.name }
    /// For networks, name and id are the same.
    public var name: String { configuration.name }
    public var creationDate: Date { configuration.creationDate }
    /// Empty where any of the configuration's labels isn't valid.
    public var labels: ResourceLabels { (try? ResourceLabels(configuration.labels)) ?? ResourceLabels() }

    /// Whether the system made the network itself, so it can't be deleted.
    public var isBuiltin: Bool { configuration.isBuiltin }

    public init(configuration: NetworkConfiguration) {
        self.configuration = configuration
    }
}

// Coded with the id alongside, so a network can be read back in the same shape.
extension NetworkResource {
    enum CodingKeys: String, CodingKey {
        case id
        case configuration
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(id, forKey: .id)
        try container.encode(configuration, forKey: .configuration)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.configuration = try container.decode(NetworkConfiguration.self, forKey: .configuration)
    }
}
