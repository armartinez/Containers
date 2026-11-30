//
//  ContainerSystemTests.swift
//  ContainersCoreTests
//
//  Starting and stopping the container system, and stopping a start that is under way.
//

import Foundation
import Testing

@testable import ContainersCore

/// A start that never finishes of its own accord, so that only cancelling
/// brings it to an end.
@MainActor
private final class NeverFinishingSystem: ContainerSystem {
    private(set) var didFinish = false

    override func launch(appRoot: URL, installingKernel: Bool) async throws {
        status = .starting

        defer {
            settleStopped()
        }

        try await Task.sleep(for: .seconds(30))

        didFinish = true
    }
}

/// Needs the kernel, as the real system does the first time it starts.
@MainActor
private final class MissingKernelSystem: ContainerSystem {
    override func launch(appRoot: URL, installingKernel: Bool) async throws {
        startupError = ContainerSystem.SetupError.kernelInstallNotConfirmed
        throw ContainerSystem.SetupError.kernelInstallNotConfirmed
    }
}

@Suite("Container system", .serialized)
@MainActor
struct ContainerSystemTests {

    @Test("Start system")
    func startSystem() async throws {
        let containerSystem = MockContainerSystem()

        let appRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-containers-\(UUID().uuidString)")

        try await containerSystem.start(appRoot: appRoot)

        #expect(containerSystem.status == .running)

        try await containerSystem.stop()
    }

    @Test("Start twice")
    func startTwice() async throws {
        let containerSystem = MockContainerSystem()

        let appRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-containers-\(UUID().uuidString)")

        try await containerSystem.start(appRoot: appRoot)
        #expect(containerSystem.status == .running)

        // Starting again should not cause error
        try await containerSystem.start(appRoot: appRoot)
        #expect(containerSystem.status == .running)

        try await containerSystem.stop()
    }

    @Test("Stop system")
    func stopSystem() async throws {
        let containerSystem = MockContainerSystem()

        // Ensure system is started
        let appRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-containers-\(UUID().uuidString)")

        try await containerSystem.start(appRoot: appRoot)
        #expect(containerSystem.status == .running)

        // Stop the system
        try await containerSystem.stop()

        #expect(containerSystem.status == .notStarted)
    }

    /// The sheet that offers to stop a first run is not always the thing that
    /// began it: the dashboard starts the system on later launches and the
    /// sheet only opens onto the work. Cancelling has to reach it either way.
    @Test("Cancel start begun elsewhere")
    func cancelsStartBegunElsewhere() async throws {
        let containerSystem = NeverFinishingSystem()

        // Whoever is waiting here never cancels its own task, the way the
        // dashboard's start task does not.
        let work = Task { try await containerSystem.start(appRoot: .temporaryDirectory) }

        while containerSystem.status != .starting {
            try await Task.sleep(for: .milliseconds(10))
        }

        containerSystem.cancelStart()

        await #expect(throws: CancellationError.self) {
            try await work.value
        }

        #expect(containerSystem.didFinish == false)
        #expect(containerSystem.status == .notStarted)
    }

    @Test("Cancel start from caller")
    func cancelsStartFromTheCaller() async throws {
        let containerSystem = NeverFinishingSystem()

        let work = Task { try await containerSystem.start(appRoot: .temporaryDirectory) }

        while containerSystem.status != .starting {
            try await Task.sleep(for: .milliseconds(10))
        }

        work.cancel()

        await #expect(throws: CancellationError.self) {
            try await work.value
        }

        #expect(containerSystem.didFinish == false)
    }

    @Test("Doesn't download the kernel until asked to")
    func waitsForKernelConfirmation() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let containerSystem = MockContainerSystem()
        try await containerSystem.launch(appRoot: directory.url, installingKernel: false)

        await #expect(throws: ContainerSystem.SetupError.kernelInstallNotConfirmed) {
            try await containerSystem.installPrerequisites(installingKernel: false)
        }

        #expect(containerSystem.setupProgress == nil)

        try await containerSystem.shutdown()
    }

    @Test("A start waiting for the kernel leaves the system stopped")
    func reportsKernelConfirmation() {
        let containerSystem = MockContainerSystem()

        containerSystem.startupError = ContainerSystem.SetupError.kernelInstallNotConfirmed

        // Stopped, not failed: the kernel is asked about when the user starts the system.
        #expect(containerSystem.status == .notStarted)
        #expect(containerSystem.needsKernelConfirmation)
    }

    @Test("A start stops for the kernel")
    func stopsForKernel() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let containerSystem = MissingKernelSystem()

        await #expect(throws: ContainerSystem.SetupError.kernelInstallNotConfirmed) {
            try await containerSystem.start(appRoot: directory.url)
        }

        #expect(containerSystem.needsKernelConfirmation)
        #expect(containerSystem.status == .notStarted)
    }

    @Test("Cancel with nothing starting")
    func cancelsNothingSafely() {
        let containerSystem = NeverFinishingSystem()

        containerSystem.cancelStart()

        #expect(containerSystem.status == .notStarted)
    }

    @Test("Starting removes what work the app quit or crashed during left, and keeps the folders")
    func removesInterruptedWork() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let leftovers = ["content/ingest/session", "snapshots/ingest/unpack", "builder/build/out.tar"]
        let kept = "content/blobs/sha256/kept"

        for path in leftovers + [kept] {
            try directory.write("partial", to: path)
        }

        MockContainerSystem().removeInterruptedWork(appRoot: directory.url)

        for folder in ContainerSystem.workFolders(in: directory.url) {
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        }

        #expect(FileManager.default.fileExists(atPath: directory.appending(kept).path))
    }
}
