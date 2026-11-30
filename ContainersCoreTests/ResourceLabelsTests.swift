//
//  ResourceLabelsTests.swift
//  ContainersCoreTests
//
//  Which label keys and values a resource can carry.
//

import Foundation
import Testing

@testable import ContainersCore

@Suite("Resource labels")
struct ResourceLabelsTests {
    @Test(
        "Accepts Docker and OCI style keys",
        arguments: [
            "com.example.team",
            "com.apple.container.resource.role",
            "example.com/owner",
            "a",
        ]
    )
    func acceptsValidKeys(_ key: String) throws {
        let labels = try ResourceLabels([key: "value"])

        #expect(labels[key] == "value")
    }

    @Test("Refuses keys with capitals, spaces or edge dashes", arguments: ["Team", "my key", "-team", "team-", ""])
    func refusesInvalidKeys(_ key: String) {
        #expect(throws: ResourceLabels.LabelError.self) {
            try ResourceLabels([key: "value"])
        }
    }

    @Test("Refuses a key longer than the limit")
    func refusesLongKey() {
        let key = String(repeating: "a", count: ResourceLabels.keyLengthMax + 1)

        #expect(throws: ResourceLabels.LabelError.keyTooLong(key)) {
            try ResourceLabels([key: "value"])
        }
    }

    @Test("Refuses a label longer than the limit")
    func refusesLongLabel() {
        let value = String(repeating: "v", count: ResourceLabels.labelLengthMax)

        #expect(throws: ResourceLabels.LabelError.labelTooLong(key: "key")) {
            try ResourceLabels(["key": value])
        }
    }

    @Test("Codes as a plain dictionary, and refuses an invalid one when read back")
    func codesAsDictionary() throws {
        let labels = try ResourceLabels(["com.example.team": "web"])
        let data = try JSONEncoder().encode(labels)

        #expect(try JSONDecoder().decode([String: String].self, from: data) == ["com.example.team": "web"])
        #expect(throws: ResourceLabels.LabelError.self) {
            try JSONDecoder().decode(ResourceLabels.self, from: Data(#"{"Bad Key": "x"}"#.utf8))
        }
    }

    @Test("A network the system made is built in, and others aren't")
    func builtinNetwork() throws {
        let builtin = NetworkResource(configuration: try .builtin(subnet: nil))
        let custom = NetworkResource(configuration: try NetworkConfiguration(name: "backend"))

        #expect(builtin.labels.isBuiltin)
        #expect(builtin.isBuiltin)
        #expect(!custom.labels.isBuiltin)
    }

    @Test("A resource with an invalid label has none")
    func invalidLabelsAreDropped() {
        let volume = VolumeResource(configuration: VolumeConfiguration(name: "data", labels: ["Bad Key": "x"]))

        #expect(volume.labels.isEmpty)
        #expect(volume.configuration.labels == ["Bad Key": "x"])
    }
}
