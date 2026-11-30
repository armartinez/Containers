//
//  ActivityCenter.swift
//  Containers
//
//  Created by Axel Martinez on 12/09/2026.
//

import ContainersCore
import Foundation
import Observation

/// An action the user took anywhere in the app. It executes until its
/// work is done and the lists showing its resources have read the outcome.
@Observable
@MainActor
final class ContainerSystemTask: Identifiable {
    /// What a task works on, which identifies it, as two tasks never work on
    /// the same thing at once: a resource, or the archive a load reads.
    nonisolated enum Subject: Hashable, Sendable {
        case resource(ResourceID)
        /// A load, which learns the image it makes only once it has read the archive.
        case archive(URL)
    }

    nonisolated let id: Subject
    /// What the work acts on or makes. Learned as the work goes where it
    /// isn't known in advance, as loading an archive learns its image.
    fileprivate(set) var target: ResourceID?
    /// Every resource the work makes, which no other work can start on while it runs. Only work that
    /// learns what it makes claims them, as a load that holds several images does.
    @ObservationIgnored fileprivate var claims: Set<ResourceID> = []
    fileprivate(set) var title: String
    fileprivate(set) var error: (any Error)?
    fileprivate(set) var reportID: String?
    fileprivate(set) var isStopped = false
    fileprivate(set) var startedAt: Date?
    /// A new one for every run, so a retry starts from nothing.
    fileprivate(set) var progress: ProgressObserver?

    fileprivate var execution: Task<Void, Never>?

    /// A stopped run can take a moment to wind down, and must not speak
    /// for a retry begun since.
    @ObservationIgnored fileprivate var attempt = 0

    fileprivate let work: (Progress) async throws -> ResourceID?

    /// The kind of resource the work acts on or makes, known even before its target is.
    let kind: ResourceID.Kind
    let subtitle: String
    let canRetry: Bool
    let failureTitle: String
    /// Off where the resource's own state already shows the work under way.
    let showsProgress: Bool

    /// One that succeeded is dropped, so only a failure or a stop ends it.
    var isExecuting: Bool {
        error == nil && !isStopped
    }

    fileprivate init(
        id: Subject,
        kind: ResourceID.Kind,
        target: ResourceID?,
        title: String,
        subtitle: String,
        failureTitle: String,
        canRetry: Bool,
        showsProgress: Bool,
        work: @escaping (Progress) async throws -> ResourceID?
    ) {
        self.id = id
        self.kind = kind
        self.target = target
        self.title = title
        self.subtitle = subtitle
        self.failureTitle = failureTitle
        self.canRetry = canRetry
        self.showsProgress = showsProgress
        self.work = work
    }

    /// Whether the work acts on or makes `target`.
    fileprivate func covers(_ target: ResourceID) -> Bool {
        self.target == target || claims.contains(target)
    }

    fileprivate func reportKind(for error: any Error) -> Report.Kind {
        if error is BuildFailure { return .build }

        switch kind {
        case .image: return .image
        case .container: return .container
        case .volume: return .volume
        }
    }
}

/// Work refused because other work on the same resource is under way.
struct WorkUnderWayError: LocalizedError {
    let target: ResourceID

    var errorDescription: String? {
        "“\(target.name)” is being changed by other work. Try again once it has finished."
    }
}

@Observable
@MainActor
final class ActivityCenter {
    private(set) var tasks: [ContainerSystemTask] = []

    /// The lists on screen, so a task can wait for them to read its
    /// outcome before it stops executing.
    @ObservationIgnored private var listReloaders: [ResourceID.Kind: [UUID: () async -> Void]] = [:]

    private let reportManager: ReportManager

    init(reportManager: ReportManager) {
        self.reportManager = reportManager
    }

    func tasks(ofKind kind: ResourceID.Kind) -> [ContainerSystemTask] {
        tasks.filter { $0.kind == kind && !isSpent($0) }
    }

    /// Starts work on `target`, in place of work there that has ended. Does
    /// nothing while other work on it executes, which its row already shows.
    func start(
        on target: ResourceID,
        title: String? = nil,
        subtitle: String = "",
        failureTitle: String,
        canRetry: Bool = true,
        showsProgress: Bool = true,
        work: @escaping (Progress) async throws -> Void
    ) {
        if let earlier = task(on: target) {
            guard !earlier.isExecuting else { return }
            drop(earlier)
        }

        add(
            ContainerSystemTask(
                id: .resource(target),
                kind: target.kind,
                target: target,
                title: title ?? target.name,
                subtitle: subtitle,
                failureTitle: failureTitle,
                canRetry: canRetry,
                showsProgress: showsProgress
            ) { progress in
                try await work(progress)
                return nil
            }
        )
    }

    /// Starts work that makes a resource of `kind` from `archive`, which it
    /// learns only as it goes and `work` answers with. Does nothing while
    /// other work on the archive executes.
    func start(
        making kind: ResourceID.Kind,
        from archive: URL,
        title: String? = nil,
        subtitle: String = "",
        failureTitle: String,
        canRetry: Bool = true,
        showsProgress: Bool = true,
        work: @escaping (Progress) async throws -> ResourceID?
    ) {
        if let earlier = task(.archive(archive)) {
            guard !earlier.isExecuting else { return }
            drop(earlier)
        }

        add(
            ContainerSystemTask(
                id: .archive(archive),
                kind: kind,
                target: nil,
                title: title ?? archive.lastPathComponent,
                subtitle: subtitle,
                failureTitle: failureTitle,
                canRetry: canRetry,
                showsProgress: showsProgress,
                work: work
            )
        )
    }

    func stop(_ id: ContainerSystemTask.ID) {
        guard let task = task(id), task.isExecuting else { return }

        task.isStopped = true
        task.execution?.cancel()
    }

    func retry(_ id: ContainerSystemTask.ID) {
        guard let task = task(id), task.canRetry,
            !task.isExecuting
        else {
            return
        }

        task.error = nil
        task.reportID = nil
        task.isStopped = false

        run(task)
    }

    func isWorking(on target: ResourceID) -> Bool {
        task(on: target)?.isExecuting == true
    }

    /// Claims `targets` for the work on `subject`, which learns what it will make before it makes it, as a
    /// load does once it has read the archive. From then on, no other work starts on them, and the work's
    /// row becomes the first one's.
    ///
    /// - Parameters:
    ///   - targets: What the work will make.
    ///   - subject: The work's subject.
    /// - Throws: ``WorkUnderWayError`` if other work on any of them executes, which the work should fail with
    ///   before it makes anything.
    func claim(_ targets: [ResourceID], forWorkOn subject: ContainerSystemTask.Subject) throws {
        guard let task = task(subject), task.isExecuting else { return }

        let others = tasks.filter { other in other !== task && targets.contains(where: other.covers) }

        if let busy = others.first(where: \.isExecuting), let target = targets.first(where: busy.covers) {
            throw WorkUnderWayError(target: target)
        }

        // Work on them that has ended goes, as starting work on a resource replaces it.
        for other in others {
            drop(other)
        }

        task.claims = Set(targets)

        if task.target == nil {
            task.target = targets.first
        }
    }

    /// Registers a list on screen that shows resources of `kind`. Remove it
    /// with `removeListReloader(_:ofKind:)` once the list goes.
    func addListReloader(_ id: UUID, ofKind kind: ResourceID.Kind, reload: @escaping () async -> Void) {
        listReloaders[kind, default: [:]][id] = reload
    }

    func removeListReloader(_ id: UUID, ofKind kind: ResourceID.Kind) {
        listReloaders[kind]?[id] = nil
    }

    func remove(_ id: ContainerSystemTask.ID) {
        guard let task = task(id) else { return }

        task.execution?.cancel()
        drop(task)
    }

    func forgetFailures(reportedAs reportIDs: Set<String>) {
        tasks.removeAll { task in
            !task.isExecuting && task.reportID.map(reportIDs.contains) == true
        }
    }

    /// A failure's mark leads to its report, so once that is read it goes.
    private func isSpent(_ task: ContainerSystemTask) -> Bool {
        guard task.error != nil, let reportID = task.reportID else {
            return false
        }

        return reportManager.isRead(id: reportID)
    }

    private func task(_ id: ContainerSystemTask.ID) -> ContainerSystemTask? {
        tasks.first { $0.id == id }
    }

    /// There is only ever one, as work doesn't start on a target while other work on it executes.
    private func task(on target: ResourceID) -> ContainerSystemTask? {
        tasks.first { $0.covers(target) }
    }

    private func add(_ task: ContainerSystemTask) {
        tasks.append(task)
        run(task)
    }

    private func run(_ task: ContainerSystemTask) {
        task.attempt += 1
        task.startedAt = Date()

        let attempt = task.attempt
        let reportManager = reportManager
        let progress = Progress.discreteProgress(totalUnitCount: 0)

        task.progress = ProgressObserver(progress)
        task.execution = Task { [weak self] in
            do {
                let made = try await task.work(progress)

                guard task.attempt == attempt else { return }

                if let made, made != task.target {
                    task.target = made
                    task.title = made.name
                }

                await self?.reloadLists(ofKind: task.kind)

                self?.drop(task)
            } catch {
                guard task.attempt == attempt, !task.isStopped else { return }

                // A failed action can still have changed its resource.
                await self?.reloadLists(ofKind: task.kind)

                guard task.attempt == attempt, !task.isStopped else { return }

                task.error = error

                let entry = await reportManager.record(
                    kind: task.reportKind(for: error),
                    name: task.title,
                    message: task.failureTitle,
                    error: error,
                    startedAt: task.startedAt
                )

                task.reportID = entry?.id
            }
        }
    }

    /// A list that isn't on screen reads everything again when it appears.
    /// Unstructured, so stopping the task can't cancel a list's load
    /// and have it report a failure.
    private func reloadLists(ofKind kind: ResourceID.Kind) async {
        let reloaders = listReloaders[kind, default: [:]].values

        await Task {
            for reload in reloaders {
                await reload()
            }
        }.value
    }

    private func drop(_ task: ContainerSystemTask) {
        tasks.removeAll { $0 === task }
    }
}

// MARK: - Entries

extension ActivityCenter {
    /// Entries for `resources`, each with the work under way on it, or else
    /// the unread failure reported about it where `showsReport` allows.
    ///
    /// With `includesPending`, work of `kind` with no entry yet gets one, keyed
    /// by what it will make, so it becomes that resource's entry in place.
    func entries<Resource: ResourceIdentifiable>(
        for resources: [Resource],
        ofKind kind: ResourceID.Kind,
        reportKinds: Set<Report.Kind>,
        showsReport: (Resource) -> Bool = { _ in true },
        isInUse: (Resource) -> Bool = { _ in false },
        includesPending: Bool = false
    ) -> [ResourceEntry<Resource>] {
        let working = tasks(ofKind: kind)
        let entries = resources.map { resource in
            var entry = ResourceEntry(resource, isInUse: isInUse(resource))

            if let task = working.first(where: { $0.target == resource.resourceID }) {
                entry.task = ContainerSystemTask.Snapshot(task)
            } else if showsReport(resource),
                let report = reportManager.latestReport(named: resource.resourceID.name, ofKind: reportKinds),
                !report.isRead
            {
                entry.task = ContainerSystemTask.Snapshot(report: report)
            }

            return entry
        }

        guard includesPending else { return entries }

        let shownIDs = Set(entries.map(\.id))
        let pending =
            working
            .map { ResourceEntry<Resource>(pending: $0) }
            .filter { !shownIDs.contains($0.id) }

        return pending + entries
    }
}
