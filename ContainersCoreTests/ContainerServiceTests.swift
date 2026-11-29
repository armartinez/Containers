//
//  ContainerServiceTests.swift
//  ContainersCoreTests
//
//  Created by Axel Martinez on 2026/02/08.
//

import Containerization
import ContainerizationError
import ContainerizationOCI
import Foundation
import Logging
import Testing

@testable import ContainersCore

@Suite("Container service")
struct ContainerServiceTests {
    private func makeService(in directory: TemporaryDirectory) throws -> ContainerService {
        let log = Logger(label: "tests.containers")
        let imagesRoot = directory.appending("images")
        let contentStore = try LocalContentStore(path: imagesRoot.appendingPathComponent("content"))
        let images = try ImageService(
            contentStore: contentStore,
            imageStore: try ImageStore(path: imagesRoot, contentStore: contentStore),
            snapshotsPath: imagesRoot.appendingPathComponent("snapshots"),
            log: log
        )

        return try ContainerService(
            appRoot: directory.url,
            imageService: images,
            networkService: NetworkService(appRoot: directory.url, log: log),
            log: log
        )
    }

    /// Writes the files a container's bundle is read back from at launch.
    private func writeBundle(
        id: String,
        labels: [String: String] = [:],
        autoRemove: Bool = false,
        in directory: TemporaryDirectory
    ) throws {
        let path = directory.appending("containers/\(id)")

        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)

        var configuration = ContainerConfiguration(
            id: id,
            image: ImageDescription(
                reference: "docker.io/library/alpine:latest",
                descriptor: Descriptor(mediaType: "", digest: "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", size: 0)
            ),
            process: ProcessConfiguration(executable: "/bin/sh")
        )
        configuration.labels = labels

        let bundle = Bundle(path: path)

        try bundle.write(filename: "config.json", value: configuration)
        try bundle.write(filename: "options.json", value: ContainerCreateOptions(autoRemove: autoRemove))
    }

    @Test("A container is set up with its sysctls, init, shared memory and DNS")
    func configuresContainer() throws {
        var configuration = ContainerConfiguration(
            id: "web",
            image: ImageDescription(
                reference: "docker.io/library/alpine:latest",
                descriptor: Descriptor(mediaType: "", digest: "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", size: 0)
            ),
            process: ProcessConfiguration(executable: "/bin/sh")
        )
        configuration.sysctls = ["net.core.somaxconn": "1024"]
        configuration.useInit = true
        configuration.shmSize = 1_048_576
        configuration.maskedPaths = []
        configuration.networks = [AttachmentConfiguration(network: "default", options: AttachmentOptions(hostname: "web.test."))]
        configuration.dns = ContainerConfiguration.DNSConfiguration(nameservers: [])

        var czConfig = LinuxContainer.Configuration()

        try ContainerService.configureContainer(
            czConfig: &czConfig,
            config: configuration,
            precomputedMounts: [],
            precomputedSockets: [],
            defaultNameservers: ["192.168.64.1"]
        )

        #expect(czConfig.sysctl["net.core.somaxconn"] == "1024")
        #expect(czConfig.sysctl["vm.overcommit_memory"] == "1")
        #expect(czConfig.sysctl["vm.max_map_count"] == "262144")
        #expect(czConfig.useInit)
        #expect(czConfig.maskedPaths.isEmpty)
        #expect(czConfig.readonlyPaths == LinuxContainer.defaultReadonlyPaths())
        #expect(czConfig.hostname == "web")
        #expect(czConfig.dns?.nameservers == ["192.168.64.1"])

        let shm = try #require(czConfig.mounts.first { $0.destination == "/dev/shm" })
        #expect(shm.options.filter { $0.hasPrefix("size=") } == ["size=1048576"])
    }

    @Test("Empty root lists no containers")
    func emptyRootListsNothing() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let service = try makeService(in: directory)

        #expect(await service.list().isEmpty)
    }

    @Test("Bundles on disk load as stopped")
    func loadsBundlesAsStopped() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        try writeBundle(id: "web", in: directory)
        try writeBundle(id: "db", in: directory)

        let containers = try await makeService(in: directory).list()

        #expect(containers.map(\.id) == ["db", "web"])
        #expect(containers.allSatisfy { $0.status == .stopped })
    }

    @Test("Auto-remove bundles are reaped at launch")
    func reapsAutoRemoveBundles() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        try writeBundle(id: "keep", in: directory)
        try writeBundle(id: "temporary", autoRemove: true, in: directory)

        let containers = try await makeService(in: directory).list()

        #expect(containers.map(\.id) == ["keep"])
        #expect(!FileManager.default.fileExists(atPath: directory.appending("containers/temporary").path))
    }

    @Test("An unreadable bundle, which an interrupted creation leaves, is removed")
    func removesUnreadableBundle() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        try writeBundle(id: "web", in: directory)
        try directory.write("not a bundle", to: "containers/broken/notes.txt")

        let containers = try await makeService(in: directory).list()

        #expect(containers.map(\.id) == ["web"])
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("containers/broken").path))
    }

    @Test("List filters by status, label and name")
    func filtersList() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        try writeBundle(id: "web-frontend", labels: ["tier": "web"], in: directory)
        try writeBundle(id: "web-backend", labels: ["tier": "api"], in: directory)
        try writeBundle(id: "db", labels: ["tier": "data"], in: directory)

        let service = try makeService(in: directory)

        #expect(await service.list(labelFilter: ["tier": "api"]).map(\.id) == ["web-backend"])
        #expect(await service.list(namePattern: "WEB").map(\.id) == ["web-backend", "web-frontend"])
        #expect(await service.list(status: .running).isEmpty)
        #expect(await service.list(status: .stopped).count == 3)
    }

    @Test("Delete removes the bundle")
    func deleteRemovesBundle() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        try writeBundle(id: "web", in: directory)

        let service = try makeService(in: directory)

        try await service.delete(id: "web")

        #expect(await service.list().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.appending("containers/web").path))
    }

    @Test("Unknown container throws not found")
    func unknownContainerThrows() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let service = try makeService(in: directory)

        await #expect(throws: ContainerizationError.self) {
            try await service.delete(id: "missing")
        }
        await #expect(throws: ContainerizationError.self) {
            try await service.stop(id: "missing", options: ContainerStopOptions())
        }
    }

    @Test("Stopped container can't exec")
    func stoppedContainerCannotExec() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        try writeBundle(id: "web", in: directory)

        let service = try makeService(in: directory)

        await #expect(throws: ContainerizationError.self) {
            _ = try await service.exec(id: "web", arguments: ["true"])
        }
        #expect(await service.stats().isEmpty)
    }
}
