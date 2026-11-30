//
//  ContainerSystemTask+Snapshot.swift
//  Containers
//
//  Created by Axel Martinez on 12/09/2026.
//

import ContainersCore
import Foundation

extension ContainerSystemTask {
    nonisolated struct Snapshot: Hashable, Sendable {
        enum Phase: Hashable, Sendable {
            case executing
            case stopped
            case failed(reportID: String?)
        }

        enum Source: Sendable {
            case work(ContainerSystemTask)
            case report(Report)
        }

        /// Nil for a failure read back from a report, which has no task left.
        let taskID: ContainerSystemTask.ID?
        /// What the work acts on or makes, where that's known.
        let target: ResourceID?
        let title: String
        let subtitle: String
        let phase: Phase
        let source: Source

        init(report: Report) {
            self.taskID = nil
            self.target = nil
            self.title = report.name
            self.subtitle = ""
            self.phase = .failed(reportID: report.id)
            self.source = .report(report)
        }

        @MainActor
        init(_ task: ContainerSystemTask) {
            self.taskID = task.id
            self.target = task.target
            self.title = task.title
            self.subtitle = task.subtitle
            self.source = .work(task)

            if task.error != nil {
                self.phase = .failed(reportID: task.reportID)
            } else if task.isStopped {
                self.phase = .stopped
            } else {
                self.phase = .executing
            }
        }

        var isExecuting: Bool { phase == .executing }
        var isStopped: Bool { phase == .stopped }

        var reportID: String? {
            guard case .failed(let reportID) = phase else { return nil }

            return reportID
        }

        var isReported: Bool {
            guard case .report = source else { return false }

            return true
        }

        static func == (lhs: Snapshot, rhs: Snapshot) -> Bool {
            lhs.taskID == rhs.taskID && lhs.target == rhs.target && lhs.title == rhs.title
                && lhs.subtitle == rhs.subtitle && lhs.phase == rhs.phase
                && lhs.source.isSame(as: rhs.source)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(taskID)
            hasher.combine(target)
            hasher.combine(phase)
        }
    }
}

@MainActor
extension ContainerSystemTask.Snapshot {
    var canRetry: Bool {
        guard case .work(let task) = source else { return false }
        return task.canRetry
    }

    var failureTitle: String? {
        switch source {
        case .work(let task): task.error.map { _ in task.failureTitle }
        case .report(let report): report.message
        }
    }

    var failureMessage: String? {
        switch source {
        case .work(let task): task.error?.alertMessage
        case .report(let report): report.message
        }
    }

    /// A failure or a stop always shows, so it can be read or run again.
    var showsProgress: Bool {
        guard isExecuting, case .work(let task) = source else { return true }

        return task.showsProgress
    }

    var step: String { progress?.localizedDescription ?? "" }
    var detail: String { progress?.localizedAdditionalDescription ?? "" }
    var fraction: Double? { progress?.fractionCompleted }

    private var progress: ProgressObserver? {
        guard case .work(let task) = source else { return nil }

        return task.progress
    }
}

extension ContainerSystemTask.Snapshot.Source {
    nonisolated fileprivate func isSame(as other: Self) -> Bool {
        switch (self, other) {
        case (.work(let lhs), .work(let rhs)): lhs === rhs
        case (.report(let lhs), .report(let rhs)): lhs.id == rhs.id
        default: false
        }
    }
}
