//
//  SystemConfigurationTests.swift
//  ContainersCoreTests
//
//  Reading and writing the settings in a system folder's config.toml.
//

import Foundation
import Testing

@testable import ContainersCore

@Suite("System configuration")
struct SystemConfigurationTests {
    @Test("Reads the settings from the folder, with the defaults for the rest")
    func readsSystemConfiguration() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        try directory.write(
            """
            [kernel]
            url = "https://example.com/kernel.tar.zst"

            [container]
            cpus = 8
            memory = "4g"

            [build]
            memory = "2048MB"
            rosetta = false

            [dns]
            domain = "test"

            [registry]
            domain = "registry.example.com"

            [vminit]
            image = "ghcr.io/example/vminit:custom"
            """,
            to: "config/config.toml"
        )

        let configuration = await SystemConfiguration.load(appRoot: directory.url)

        #expect(configuration.kernelURL == "https://example.com/kernel.tar.zst")
        #expect(configuration.kernelDigest == nil)
        #expect(configuration.kernelBinaryPath == SystemConfiguration.defaults.kernelBinaryPath)
        #expect(configuration.containerCPUs == 8)
        #expect(configuration.containerMemoryInBytes == 4 * 1024 * 1024 * 1024)
        #expect(configuration.buildMemoryInBytes == 2048 * 1024 * 1024)
        #expect(configuration.buildCPUs == SystemConfiguration.defaults.buildCPUs)
        #expect(!configuration.buildRosetta)
        #expect(configuration.dnsDomain == "test")
        #expect(configuration.registryDomain == "registry.example.com")
        #expect(configuration.initImage == "ghcr.io/example/vminit:custom")
        #expect(configuration.builderImage == SystemConfiguration.defaults.builderImage)
    }

    @Test("Without a config.toml, the defaults apply")
    func usesDefaults() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        let configuration = await SystemConfiguration.load(appRoot: directory.url)

        #expect(configuration == SystemConfiguration.defaults)
        #expect(configuration.containerCPUs == 4)
        #expect(configuration.containerMemoryInBytes == 1024 * 1024 * 1024)
    }

    @Test("Writes only what differs from the defaults, in a file that reads back the same")
    func writesConfiguration() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }

        var configuration = SystemConfiguration.defaults
        configuration.containerCPUs = 6
        configuration.buildMemoryInBytes = 3 * 1024 * 1024 * 1024
        configuration.dnsDomain = "my \"lab\""

        try configuration.write(to: directory.url)

        let text = try String(contentsOf: directory.appending("config/config.toml"), encoding: .utf8)

        #expect(!text.contains("[kernel]"))
        #expect(text.contains("[container]\ncpus = 6"))
        #expect(await SystemConfiguration.load(appRoot: directory.url) == configuration)

        try SystemConfiguration.defaults.write(to: directory.url)

        #expect(!FileManager.default.fileExists(atPath: directory.appending("config/config.toml").path))
    }
}
