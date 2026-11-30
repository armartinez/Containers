//
//  ResourceID.swift
//  Containers
//
//  Created by Axel Martinez on 22/11/2026.
//

import ContainerizationOCI
import ContainersCore
import Foundation

/// What work can be done on: a container, an image or a volume, known by the name that is unique among its kind.
nonisolated enum ResourceID: Hashable, Sendable {
    case container(String)
    /// Known by its normalized reference, as each reference is an image of its own even where several share a digest.
    case image(String)
    case volume(String)

    enum Kind: Hashable, Sendable {
        case container
        case image
        case volume
    }

    /// An image's, by its reference as the registry knows it, so a fetched image is recognized as the one asked for.
    init(imageReference reference: String) {
        self = .image((try? Reference.normalized(reference).description) ?? reference)
    }

    var kind: Kind {
        switch self {
        case .container: .container
        case .image: .image
        case .volume: .volume
        }
    }

    /// The name the resource is known by, which reports are filed under too.
    var name: String {
        switch self {
        case .container(let name), .image(let name), .volume(let name): name
        }
    }
}

/// A resource that work can be done on, known by a ``ResourceID``.
nonisolated protocol ResourceIdentifiable: ManagedResource {
    var resourceID: ResourceID { get }
}

extension ManagedContainer: ResourceIdentifiable {
    nonisolated var resourceID: ResourceID { .container(id) }
}

extension VolumeResource: ResourceIdentifiable {
    nonisolated var resourceID: ResourceID { .volume(name) }
}

extension ImageResource: ResourceIdentifiable {
    /// An image with no reference to be known by, such as one a retagged build left behind, keeps to its digest.
    nonisolated var resourceID: ResourceID {
        guard !name.isEmpty, !name.contains("<none>") else {
            return .image(configuration.descriptor.digest)
        }

        return ResourceID(imageReference: name)
    }
}
