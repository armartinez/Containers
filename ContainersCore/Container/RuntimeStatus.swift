//
//  RuntimeStatus.swift
//  Containers
//

import Foundation

/// Where a container is in its lifecycle.
public enum RuntimeStatus: String, Sendable, Codable, Hashable {
    case starting
    case running
    case stopped
    case stopping
    case unknown
}
