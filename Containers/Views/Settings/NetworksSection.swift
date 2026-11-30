//
//  NetworksSection.swift
//  Containers
//
//  Created by Axel Martinez on 2026/10/31.
//

import ContainerizationExtras
import ContainersCore
import SwiftUI

/// The networks containers attach to, kept in the system's folder.
struct NetworksSection: View {
    @Environment(NetworkManager.self) private var networkManager
    @Environment(ContainerSystem.self) private var containerSystem

    @State private var networks: [NetworkResource] = []
    @State private var isCreating = false
    @State private var errorAlert: ErrorAlert?

    private var canChange: Bool {
        containerSystem.isRunning
    }

    var body: some View {
        SettingsSection {
            NetworksHeader {
                if NetworkManager.supportsCustomNetworks {
                    Button("Create Network…") {
                        isCreating = true
                    }
                    .disabled(!canChange)
                }
            }

            if !containerSystem.isRunning {
                Text("Start the container system to see its networks.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(networks) { network in
                    NetworkRow(network: network, canDelete: canChange) {
                        delete(network)
                    }
                }
            }
        }
        .task(id: containerSystem.status, reload)
        .sheet(isPresented: $isCreating) {
            CreateNetworkView {
                Task { await reload() }
            }
        }
        .alert($errorAlert)
    }

    private func reload() async {
        guard containerSystem.isRunning else {
            networks = []
            return
        }

        networks = (try? await networkManager.networks()) ?? []
    }

    private func delete(_ network: NetworkResource) {
        Task {
            do {
                try await networkManager.deleteNetwork(named: network.name)
                await reload()
            } catch {
                errorAlert = ErrorAlert("The network couldn’t be deleted.", error: error)
            }
        }
    }
}

private struct NetworksHeader<Accessory: View>: View {
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Networks")

                Group {
                    if NetworkManager.supportsCustomNetworks {
                        Text("New containers join the checked network unless you choose another.")
                    } else {
                        Text("New containers run on the default network. Custom networks aren’t currently supported in Containers.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            accessory
        }
    }
}

/// A network: a check beside the one in use, the name, its details and a menu of what can be done with it.
private struct NetworkRow: View {
    let network: NetworkResource
    let canDelete: Bool
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark")
                .fontWeight(.semibold)
                .opacity(network.name == NetworkConfiguration.defaultName ? 1 : 0)
                .accessibilityHidden(network.name != NetworkConfiguration.defaultName)

            Text(network.name)

            Spacer(minLength: 12)

            Text(network.configuration.ipv4Subnet?.description ?? "Automatic")
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Image(systemName: network.configuration.mode == .nat ? "globe" : "desktopcomputer")
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .help(network.configuration.mode == .nat ? "Reaches the internet through your Mac" : "Reaches only your Mac and its containers")

            // Deleting is its only option, and networks are made and deleted outside the app until custom networks
            // are supported.
            if NetworkManager.supportsCustomNetworks {
                Menu {
                    Button("Delete Network", role: .destructive, action: onDelete)
                        .disabled(network.isBuiltin || !canDelete)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Network options")
            }
        }
    }
}

#Preview {
    let networks = [
        try? NetworkConfiguration(name: "default"),
        try? NetworkConfiguration(name: "backend", ipv4Subnet: try? CIDRv4("192.168.100.0/24")),
        try? NetworkConfiguration(name: "isolated", mode: .hostOnly),
    ]
    .compactMap { $0 }
    .map(NetworkResource.init)

    SettingsSection {
        NetworksHeader {
            Button("Create Network…") {}
        }

        ForEach(networks) { network in
            NetworkRow(network: network, canDelete: true) {}
        }
    }
    .padding(24)
    .frame(width: 560)
}
