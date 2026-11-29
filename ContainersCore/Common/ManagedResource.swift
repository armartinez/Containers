//
//  ManagedResource.swift
//  Containers
//

import Foundation

/// Something the container system manages: a container, an image or a volume.
public protocol ManagedResource: Identifiable, Sendable where ID == String {
    var id: String { get }
    var name: String { get }
    var creationDate: Date { get }
    var labels: ResourceLabels { get }
}
