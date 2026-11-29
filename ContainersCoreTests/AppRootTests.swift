//
//  AppRootTests.swift
//  ContainersCoreTests
//
//  Keeping the container system's data out of the container CLI's folder.
//

import Foundation
import Testing

@testable import ContainersCore

@Suite("App root")
struct AppRootTests {
    @Test("A folder the container CLI has started in can't hold the system's data")
    func refusesCLIFolder() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        #expect(ContainerSystem.canStoreData(in: directory.url))

        try writeAPIServerPlist(in: directory.url)

        #expect(!ContainerSystem.canStoreData(in: directory.url))
    }

    @Test("The folders around and beside the container CLI's can hold the system's data")
    func acceptsFoldersAroundCLIFolder() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let cliFolder = directory.url.appending(path: "cli")
        let unrelated = directory.url.appending(path: "other")

        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        try writeAPIServerPlist(in: cliFolder)

        #expect(!ContainerSystem.canStoreData(in: cliFolder))
        #expect(ContainerSystem.canStoreData(in: directory.url))
        #expect(ContainerSystem.canStoreData(in: unrelated))
    }

    @Test("The system doesn't start in the container CLI's folder")
    @MainActor
    func doesNotStartInCLIFolder() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        try writeAPIServerPlist(in: directory.url)

        let containerSystem = MockContainerSystem()

        await #expect(throws: ContainerSystem.AppRootError.containerCLIFolder) {
            try await containerSystem.start(appRoot: directory.url)
        }

        #expect(containerSystem.status == .failed)
    }

    @Test("The system starts in a folder of its own")
    @MainActor
    func startsInOwnFolder() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let containerSystem = MockContainerSystem()

        try await containerSystem.start(appRoot: directory.url)

        #expect(containerSystem.status == .running)

        try await containerSystem.stop()
    }

    private func writeAPIServerPlist(in folder: URL) throws {
        let plist = folder.appending(path: "apiserver/apiserver.plist")

        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("<plist/>".utf8).write(to: plist)
    }
}
