//
//  ImageResource+Display.swift
//  Containers
//
//  Created by Axel Martinez on 2026/02/05.
//

import Containerization
import ContainerizationOCI
import ContainersCore
import Foundation

// Nonisolated so that a column can sort by one of these, as a container's can.
nonisolated extension ImageResource {
    /// What an image with no tag is shown as wherever it is named in full.
    static let noTag = "-"

    /// The reference without its tag, as the registry's repository is called.
    var repository: String { Self.repositoryAndTag(from: name).repository }
    var tag: String { Self.repositoryAndTag(from: name).tag }
    var hasTag: Bool { tag != Self.noTag }
    /// The repository with its tag, where it has one.
    var displayName: String { hasTag ? "\(repository):\(tag)" : repository }
    var indexDigest: String { configuration.descriptor.digest }

    /// The size of the variant for this Mac, where it was read, or else of the index.
    var sizeInBytes: Int64 {
        variant(for: .current)?.size ?? configuration.descriptor.size
    }

    static func repositoryAndTag(from reference: String) -> (repository: String, tag: String) {
        guard let parsed = try? Reference.parse(reference) else {
            return (reference, noTag)
        }

        return (parsed.name, parsed.tag ?? noTag)
    }
}

// MARK: - Display Formatting

nonisolated extension ImageResource {
    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeInBytes, countStyle: .file)
    }

    var formattedCreated: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: creationDate)
    }
}

// MARK: - Entries

/// What an image's columns show and sort by, which an entry standing in for one
/// still on its way has too, named by the reference its work was asked for.
nonisolated extension ResourceEntry where Resource == ImageResource {
    var repository: String {
        resource?.repository ?? ImageResource.repositoryAndTag(from: name).repository
    }

    var tag: String {
        resource?.tag ?? ImageResource.repositoryAndTag(from: name).tag
    }

    var hasTag: Bool { tag != ImageResource.noTag }
    var displayName: String { hasTag ? "\(repository):\(tag)" : repository }
    var indexDigest: String { resource?.indexDigest ?? "" }
}
