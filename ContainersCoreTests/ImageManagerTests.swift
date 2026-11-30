//
//  ImageManagerTests.swift
//  ContainersCoreTests
//
//  Created by Axel Martinez on 2026/02/08.
//

import Containerization
import ContainerizationOCI
import Foundation
import Testing

@testable import ContainersCore

@Suite("Image manager")
struct ImageManagerTests {

    // MARK: - Setup Helper

    @MainActor
    private func setupTestSystem() async throws -> (URL, ContainerSystem) {
        let appRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-containers-\(UUID().uuidString)")

        let containerSystem = MockContainerSystem()
        try await containerSystem.start(appRoot: appRoot)

        return (appRoot, containerSystem)
    }

    // MARK: - Infrastructure Images Tests

    @Test(
        "Images the system runs itself are hidden, whatever their version",
        arguments: [
            "ghcr.io/apple/containerization/vminit:0.28.0",
            "ghcr.io/apple/containerization/vminit:0.26.5",
            "ghcr.io/apple/containerization/vminit@sha256:0123456789abcdef",
            "ghcr.io/apple/container-builder-shim/builder:0.6.1",
        ]
    )
    func hidesInfraImages(reference: String) {
        #expect(ImageManager.isInfraImage(name: reference))
    }

    @Test(
        "Other images are listed",
        arguments: [
            "docker.io/library/alpine:latest",
            "ghcr.io/apple/containerization/other:0.28.0",
            "localhost:5000/vminit:1.0",
        ]
    )
    func listsOtherImages(reference: String) {
        #expect(!ImageManager.isInfraImage(name: reference))
    }

    // MARK: - List Images Tests

    @Test("Empty store lists no images")
    @MainActor
    func emptyStoreListsNoImages() async throws {
        let (_, containerSystem) = try await setupTestSystem()

        let imageManager = ImageManager(testSystem: containerSystem)
        let images = try await imageManager.list()

        #expect(images.isEmpty)
    }

    @Test("List fails after stop")
    @MainActor
    func listFailsAfterStop() async throws {
        let (_, containerSystem) = try await setupTestSystem()

        let imageManager = ImageManager(testSystem: containerSystem)
        try await containerSystem.stop()

        await #expect(throws: (any Error).self) {
            _ = try await imageManager.list()
        }
    }

    @Test("List hides infrastructure images")
    @MainActor
    func listHidesInfrastructureImages() async throws {
        let (_, containerSystem) = try await setupTestSystem()

        let imageManager = ImageManager(testSystem: containerSystem)
        let images = try await imageManager.list()

        // Verify no infra images
        let hasInfraImages = images.contains { image in
            image.name.hasPrefix("infra:")
        }
        #expect(hasInfraImages == false)
    }

    // MARK: - Save Images Tests

    @Test("Save to directory")
    @MainActor
    func saveToDirectory() async throws {
        let (_, containerSystem) = try await setupTestSystem()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageManagerTests")
            .appendingPathComponent(UUID().uuidString)

        try FileManager.default.createDirectory(
            at: tempDir,
            withIntermediateDirectories: true
        )

        let imageManager = ImageManager(testSystem: containerSystem)
        try await imageManager.save(
            images: [],
            platform: .current,
            outputURL: tempDir.appendingPathComponent("images.tar")
        )

        // Cleanup
        try? FileManager.default.removeItem(
            at: tempDir.deletingLastPathComponent()
        )
    }

    @Test("Save empty list")
    @MainActor
    func saveEmptyList() async throws {
        let (_, containerSystem) = try await setupTestSystem()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageManagerTests")
            .appendingPathComponent(UUID().uuidString)

        try FileManager.default.createDirectory(
            at: tempDir,
            withIntermediateDirectories: true
        )

        let imageManager = ImageManager(testSystem: containerSystem)
        try await imageManager.save(
            images: [],
            platform: .current,
            outputURL: tempDir.appendingPathComponent("images.tar")
        )

        // Cleanup
        try? FileManager.default.removeItem(
            at: tempDir.deletingLastPathComponent()
        )
    }

    // MARK: - Delete Images Tests

    @Test("Delete empty list")
    @MainActor
    func deleteEmptyList() async throws {
        let (_, containerSystem) = try await setupTestSystem()

        let imageManager = ImageManager(testSystem: containerSystem)
        try await imageManager.delete(images: [])
    }

    @Test("Cleaning up deletes the snapshots no image uses, and keeps the ingest folder")
    @MainActor
    func cleanUpDeletesOrphanedSnapshots() async throws {
        let (_, containerSystem) = try await setupTestSystem()

        let service = try containerSystem.imageService
        let ingest = service.snapshotsPath.appendingPathComponent("ingest")
        let orphan = service.snapshotsPath.appendingPathComponent(String(repeating: "a", count: 64))

        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try Data(count: 4096).write(to: orphan.appendingPathComponent("snapshot"))

        let (_, freed) = try await service.cleanUpOrphanedBlobs()

        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: ingest.path))
        #expect(freed > 0)

        try await containerSystem.stop()
    }

    @Test("Reads the references a load records from the archive's index, before recording any")
    @MainActor
    func readsLayoutReferences() async throws {
        let (_, containerSystem) = try await setupTestSystem()
        let layout = FileManager.default.temporaryDirectory.appendingPathComponent("layout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: layout) }

        try FileManager.default.createDirectory(at: layout, withIntermediateDirectories: true)
        try Data(
            #"""
            {"schemaVersion": 2, "manifests": [
              {"mediaType": "application/vnd.oci.image.index.v1+json", "digest": "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "size": 1,
               "annotations": {"com.apple.containerization.image.name": "docker.io/library/nginx:latest",
                               "org.opencontainers.image.ref.name": "latest"}},
              {"mediaType": "application/vnd.oci.image.index.v1+json", "digest": "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "size": 1,
               "annotations": {"io.containerd.image.name": "docker.io/library/redis:7"}},
              {"mediaType": "application/vnd.oci.image.index.v1+json", "digest": "sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc", "size": 1}
            ]}
            """#.utf8
        ).write(to: layout.appendingPathComponent("index.json"))

        let references = try containerSystem.imageService.references(inLayout: layout)

        #expect(references == ["docker.io/library/nginx:latest", "docker.io/library/redis:7", "untagged@sha256:" + String(repeating: "c", count: 64)])

        try await containerSystem.stop()
    }

    @Test("Discarding an image a cancelled pull never recorded still deletes what nothing uses")
    @MainActor
    func discardsUnrecordedImage() async throws {
        let (_, containerSystem) = try await setupTestSystem()

        let service = try containerSystem.imageService
        let orphan = service.snapshotsPath.appendingPathComponent(String(repeating: "b", count: 64))

        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try Data(count: 4096).write(to: orphan.appendingPathComponent("snapshot"))

        await service.discard(references: ["docker.io/library/never-pulled:latest"])

        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(try await service.list().isEmpty)

        try await containerSystem.stop()
    }
}
