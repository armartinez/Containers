//
//  NetworkConfiguration.swift
//  Containers
//
//  Created by Axel Martinez on 2026/10/31.
//

import ContainerizationError
import ContainerizationExtras
import Foundation

/// A network containers attach to, kept in the system folder's `networks` store.
public struct NetworkConfiguration: Codable, Sendable, Identifiable, Equatable {
    /// The network the system makes for containers that name no other.
    public static let defaultName = "default"

    static let vmnetPlugin = "container-network-vmnet"

    public let name: String
    public let mode: NetworkMode
    public let creationDate: Date
    /// The IPv4 subnet asked for, or `nil` for one vmnet picks.
    public let ipv4Subnet: CIDRv4?
    public let ipv6Subnet: CIDRv6?
    public let labels: [String: String]
    public let plugin: String
    public let options: [String: String]

    public var id: String { name }

    /// Whether the system made the network itself, so it can't be deleted.
    public var isBuiltin: Bool {
        labels[ResourceLabels.roleKey] == ResourceLabels.builtinRole
    }

    public init(
        name: String,
        mode: NetworkMode = .nat,
        ipv4Subnet: CIDRv4? = nil,
        ipv6Subnet: CIDRv6? = nil,
        labels: [String: String] = [:],
        creationDate: Date = Date()
    ) throws {
        guard Self.isValidName(name) else {
            throw ContainerizationError(.invalidArgument, message: "invalid network name: \(name)")
        }

        self.name = name
        self.mode = mode
        self.creationDate = creationDate
        self.ipv4Subnet = ipv4Subnet
        self.ipv6Subnet = ipv6Subnet
        self.labels = labels
        self.plugin = Self.vmnetPlugin
        self.options = [:]
    }

    /// The built-in network, with the subnet the system's settings ask for.
    static func builtin(subnet: CIDRv4?) throws -> NetworkConfiguration {
        try NetworkConfiguration(name: defaultName, ipv4Subnet: subnet, labels: [ResourceLabels.roleKey: ResourceLabels.builtinRole])
    }

    /// The private address blocks (RFC 1918) vmnet takes a network's addresses from.
    private static let privateIPv4Blocks = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"].compactMap { try? CIDRv4($0) }

    /// The longest prefix that leaves a container an address, beside the three vmnet reserves.
    private static let longestIPv4Prefix = 30

    /// Parses an IPv4 subnet vmnet can make a network on, such as `192.168.100.0/24`.
    ///
    /// A sandboxed app can't make a vmnet network to try a subnet without the restricted `com.apple.vm.networking`
    /// entitlement, so this checks what vmnet requires instead. An address with host bits set, such as
    /// `192.168.100.5/24`, is kept as written; the network runs from its network address.
    ///
    /// - Parameter text: The subnet in CIDR form.
    /// - Returns: The subnet.
    /// - Throws: An `invalidArgument` error that says what's wrong with the subnet.
    public static func ipv4Subnet(parsing text: String) throws -> CIDRv4 {
        let subnet = try CIDRv4(text)

        guard Int(subnet.prefix.length) <= longestIPv4Prefix else {
            throw ContainerizationError(.invalidArgument, message: "IPv4 subnet \(subnet) is too small; use a prefix of /\(longestIPv4Prefix) or shorter")
        }

        guard privateIPv4Blocks.contains(where: { $0.lower.value <= subnet.lower.value && subnet.upper.value <= $0.upper.value }) else {
            throw ContainerizationError(
                .invalidArgument,
                message: "IPv4 subnet \(subnet) isn't private; use one inside 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16"
            )
        }

        return subnet
    }

    /// Lowercase letters, digits, `.`, `_` and `-`, starting and ending with a letter or digit, up to 63 characters.
    public static func isValidName(_ name: String) -> Bool {
        name.range(of: #"^[a-z0-9](?:[a-z0-9._-]{0,61}[a-z0-9])?$"#, options: .regularExpression) != nil
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case creationDate
        case mode
        case ipv4Subnet
        case ipv6Subnet
        case labels
        case plugin
        case options
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        name = try container.decode(String.self, forKey: .name)
        creationDate = try container.decodeIfPresent(Date.self, forKey: .creationDate) ?? Date(timeIntervalSince1970: 0)
        mode = try container.decode(NetworkMode.self, forKey: .mode)
        ipv4Subnet = try container.decodeIfPresent(String.self, forKey: .ipv4Subnet).map { try CIDRv4($0) }
        ipv6Subnet = try container.decodeIfPresent(String.self, forKey: .ipv6Subnet).map { try CIDRv6($0) }
        labels = try container.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
        plugin = try container.decodeIfPresent(String.self, forKey: .plugin) ?? Self.vmnetPlugin
        options = try container.decodeIfPresent([String: String].self, forKey: .options) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(name, forKey: .name)
        try container.encode(creationDate, forKey: .creationDate)
        try container.encode(mode, forKey: .mode)
        try container.encodeIfPresent(ipv4Subnet?.description, forKey: .ipv4Subnet)
        try container.encodeIfPresent(ipv6Subnet?.description, forKey: .ipv6Subnet)
        try container.encode(labels, forKey: .labels)
        try container.encode(plugin, forKey: .plugin)
        try container.encode(options, forKey: .options)
    }
}

public enum NetworkMode: String, Codable, Sendable, CaseIterable {
    /// Containers reach outside networks through the Mac, which translates their addresses.
    case nat
    /// Containers reach only each other and the Mac.
    case hostOnly
}
