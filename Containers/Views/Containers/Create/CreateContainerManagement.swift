//
//  CreateContainerManagementTab.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/22.
//

import ContainerizationOCI
import ContainersCore
import SwiftUI
import Virtualization

struct CreateContainerManagement: View {
    /// Which lists are open. The sheet keeps it, so that it survives switching tabs.
    struct ExpandedLists {
        var volumes = false
        var mounts = false
        var ports = false
        var capabilities = false
    }

    let networkNames: [String]
    let availableVolumes: [VolumeResource]

    @Binding var form: ContainerCreateForm
    @Binding var expandedLists: ExpandedLists

    /// Nested virtualization is refused outright by the Virtualization
    /// framework on hardware that cannot do it, so the flag is not offered
    /// where ticking it could only fail.
    private static let supportsNestedVirtualization =
        VZGenericPlatformConfiguration.isNestedVirtualizationSupported

    private static var platformOptions: [String] {
        let current = Platform.current
        var options = [current.description]

        if current.architecture == "arm64" {
            options.append("linux/amd64")
        }

        return options
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FormStack {
                FormRow(
                    title: "Platform",
                    description:
                        "Choose the image variant to run. AMD64 containers use Rosetta on Apple Silicon."
                ) {
                    FormPicker(
                        placeholder: "Platform",
                        options: Self.platformOptions,
                        selection: $form.platform
                    )
                }

                if NetworkManager.supportsCustomNetworks {
                    FormRow(
                        title: "Network",
                        description: "The network the container attaches to. Manage networks in Settings."
                    ) {
                        FormPicker(
                            placeholder: "Network",
                            options: networkNames,
                            selection: $form.network
                        )
                    }
                }

                FormRow(
                    title: "Shared memory",
                    description: "Size of /dev/shm (e.g. 64M, 1G)"
                ) {
                    FormField(
                        placeholder: "64M",
                        value: $form.sharedMemorySize
                    )
                }

                FormRow(title: "Options") {
                    options
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Divider()

            Group {
                volumesList
                mountsList
                portsList
                capabilitiesList
            }
            .padding(.horizontal)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var options: some View {
        VStack(alignment: .leading) {
            Toggle(
                "Remove the container after it stops",
                isOn: $form.options.deleteOnTermination
            )

            Toggle(
                "Mount the root filesystem as read-only",
                isOn: $form.configuration.readOnly
            )

            Toggle(isOn: $form.configuration.virtualization) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Expose virtualization capabilities to the container")

                    Text(
                        Self.supportsNestedVirtualization
                            ? "Requires host and guest support."
                            : "Nested virtualization needs an Apple silicon M3 chip or later."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .disabled(!Self.supportsNestedVirtualization)

            Toggle(
                "Forward SSH agent socket to container",
                isOn: $form.configuration.ssh
            )
        }
        .toggleStyle(.checkbox)
        .fieldProse()
    }

    private var volumesList: some View {
        FormList(
            items: $form.volumes,
            title: "Volumes",
            isExpanded: $expandedLists.volumes,
            editorDescription:
                "Select an existing volume or create an anonymous volume. To create a new named volume, use the Volumes section.",
            columnTitles: ["Source", "Target"],
            addLabel: "Add Volume",
            emptyMessage: "No Volumes",
            hasContentBelow: true,
            newItem: {
                VolumeMount(
                    source: availableVolumes.isEmpty
                        ? .anonymousVolume : .volume,
                    volumeName: availableVolumes.first?.name ?? ""
                )
            },
            rowSummary: \.summary,
            rowValues: \.columns,
            canSave: {
                !$0.trimmedTarget.isEmpty
                    && ($0.source == .anonymousVolume || !$0.trimmedVolumeName.isEmpty)
            },
            editorContent: { $volume in
                VolumeEditor(
                    mount: $volume,
                    availableVolumes: availableVolumes
                )
            }
        )
    }

    private var mountsList: some View {
        FormList(
            items: $form.mounts,
            title: "Mounts",
            isExpanded: $expandedLists.mounts,
            editorDescription:
                "Share a host path with the container, or tick Temporary mount to create an in-memory mount instead.",
            columnTitles: ["Source", "Target"],
            addLabel: "Add Mount",
            emptyMessage: "No Mounts",
            hasContentBelow: true,
            newItem: { Mount() },
            rowSummary: \.summary,
            rowValues: \.columns,
            canSave: {
                !$0.trimmedTarget.isEmpty
                    && ($0.isTemporary || $0.hostURL != nil)
            },
            editorContent: { $mount in
                MountEditor(mount: $mount)
            }
        )
    }

    private var portsList: some View {
        FormList(
            items: $form.ports,
            title: "Port Mappings",
            isExpanded: $expandedLists.ports,
            editorDescription:
                "Publish a container port on the host, so it can be reached from outside the container.",
            columnTitles: ["Host", "Container", "Protocol"],
            addLabel: "Add Port Mapping",
            emptyMessage: "No Port Mappings",
            hasContentBelow: true,
            newItem: { PortMapping() },
            rowSummary: \.summary,
            rowValues: \.columns,
            editorContent: { $port in
                PortEditor(port: $port)
            }
        )
    }

    private var capabilitiesList: some View {
        FormList(
            items: $form.capabilities,
            title: "Capabilities",
            isExpanded: $expandedLists.capabilities,
            columnTitles: ["Capability"],
            addLabel: "Add Capability",
            emptyMessage: "No Capabilities",
            newItem: { Capability() },
            rowFields: { $capability in
                [
                    .init(
                        placeholder: "CAP_NET_ADMIN",
                        text: $capability.name
                    )
                ]
            }
        )
    }
}
