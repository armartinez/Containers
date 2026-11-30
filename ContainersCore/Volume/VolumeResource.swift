//
//  VolumeResource.swift
//  Containers
//

import Foundation

/// A volume, as it was configured.
public struct VolumeResource: ManagedResource, Codable, Equatable {
    public let configuration: VolumeConfiguration

    public var id: String { configuration.name }
    public var name: String { configuration.name }
    public var creationDate: Date { configuration.creationDate }
    /// Empty where any of the configuration's labels isn't valid.
    public var labels: ResourceLabels { (try? ResourceLabels(configuration.labels)) ?? ResourceLabels() }
    public var isAnonymous: Bool { configuration.isAnonymous }

    public init(configuration: VolumeConfiguration) {
        self.configuration = configuration
    }
}

// Coded with the id alongside, so a volume can be read back in the same shape.
extension VolumeResource {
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

        self.configuration = try container.decode(VolumeConfiguration.self, forKey: .configuration)
    }
}
