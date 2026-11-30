//
//  ResourceEntry.swift
//  Containers
//
//  Created by Axel Martinez on 08/10/2026.
//

import ContainersCore
import Foundation

/// One entry in a table of resources, which a row draws: a resource, with any
/// work under way on it or the failure work left, or work that will make one,
/// standing in for it until it does.
nonisolated struct ResourceEntry<Resource: ResourceIdentifiable>: Identifiable, Sendable {
    /// The same as its work's, so an entry and the task on it are known alike.
    typealias ID = ContainerSystemTask.Subject

    let id: ID
    /// Nil while the entry only stands in for work that will make it.
    let resource: Resource?
    /// Whether a container uses the resource, which the list works out.
    let isInUse: Bool
    var task: ContainerSystemTask.Snapshot?

    init(_ resource: Resource, isInUse: Bool = false) {
        self.id = .resource(resource.resourceID)
        self.resource = resource
        self.isInUse = isInUse
    }

    /// An entry for work that will make a resource, keyed by the one it will
    /// make where that's known, so it becomes that resource's entry in place.
    @MainActor
    init(pending task: ContainerSystemTask) {
        self.id = task.target.map(ID.resource) ?? task.id
        self.resource = nil
        self.isInUse = false
        self.task = ContainerSystemTask.Snapshot(task)
    }

    /// What the entry is called: the resource's name, or what its work is called until there is one.
    var name: String { resource?.name ?? task?.title ?? "" }
    /// Whether the entry only stands in for work, rather than for something that exists.
    var isPending: Bool { resource == nil }
    /// Whether an action is under way on the resource.
    var isExecuting: Bool { task?.isExecuting == true }
    var isDisabled: Bool { isPending || isExecuting }
    /// The work the entry only stands in for, whose own menu its row gets instead.
    var pendingWork: ContainerSystemTask.Snapshot? { isPending ? task : nil }
    /// The failure marked on the entry, reported or not.
    var failure: ContainerSystemTask.Snapshot? {
        guard let task, case .failed = task.phase else { return nil }
        return task
    }
}

/// Why nothing can be done with a resource, which its row's mark explains as a task's explains the work under way.
nonisolated struct RowNotice: Hashable, Sendable {
    let title: String
    let message: String
    /// The mark's tooltip.
    let help: String
}
