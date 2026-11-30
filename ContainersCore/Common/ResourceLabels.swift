//
//  ResourceLabels.swift
//  Containers
//

import Foundation

/// The labels on a resource, each with a key that's valid for a label.
///
/// A key is one or more lowercase names separated by `/`, each made of letters and digits in parts joined by `.`,
/// with `-` allowed inside a part, such as `com.example.team` or `example.com/owner`.
public struct ResourceLabels: Sendable, Equatable {
    public enum LabelError: LocalizedError, Equatable {
        case invalidKey(String)
        case keyTooLong(String)
        case labelTooLong(key: String)

        public var errorDescription: String? {
            switch self {
            case .invalidKey(let key):
                "The label key “\(key)” isn’t valid."
            case .keyTooLong(let key):
                "The label key “\(key)” is longer than \(ResourceLabels.keyLengthMax) characters."
            case .labelTooLong(let key):
                "The label “\(key)” is longer than \(ResourceLabels.labelLengthMax) characters, with its value."
            }
        }
    }

    /// The longest a key can be.
    public static let keyLengthMax = 128

    /// The longest a label can be, written as `key=value`.
    public static let labelLengthMax = 4096

    /// The key that says what a resource is for.
    public static let roleKey = "com.apple.container.resource.role"

    /// The role of a resource the system made itself.
    public static let builtinRole = "builtin"

    public let dictionary: [String: String]

    public var isEmpty: Bool { dictionary.isEmpty }

    /// Whether the system made the resource itself, so it can't be deleted.
    public var isBuiltin: Bool { dictionary[Self.roleKey] == Self.builtinRole }

    public init() {
        self.dictionary = [:]
    }

    /// - Throws: ``LabelError`` for the first label that isn't valid.
    public init(_ dictionary: [String: String]) throws {
        for (key, value) in dictionary {
            try Self.validate(key: key, value: value)
        }

        self.dictionary = dictionary
    }

    public subscript(key: String) -> String? {
        dictionary[key]
    }

    private static let keyPattern = {
        let part = "[a-z0-9](?:[a-z0-9-]*[a-z0-9])?"
        let name = "\(part)(?:\\.\(part))*"

        return "^\(name)(?:/\(name))*$"
    }()

    private static func validate(key: String, value: String) throws {
        guard key.count <= keyLengthMax else {
            throw LabelError.keyTooLong(key)
        }

        guard key.range(of: keyPattern, options: .regularExpression) != nil else {
            throw LabelError.invalidKey(key)
        }

        guard key.count + 1 + value.count <= labelLengthMax else {
            throw LabelError.labelTooLong(key: key)
        }
    }
}

// Coded as the dictionary itself, so labels read and write as they're stored.
extension ResourceLabels: Codable {
    public init(from decoder: Decoder) throws {
        try self.init(try [String: String](from: decoder))
    }

    public func encode(to encoder: Encoder) throws {
        try dictionary.encode(to: encoder)
    }
}
