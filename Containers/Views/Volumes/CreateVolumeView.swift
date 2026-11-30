//
//  CreateVolumeView.swift
//  Containers
//
//  Created by Axel Martinez on 2025/11/03.
//

import ContainerizationOCI
import ContainersCore
import SwiftUI

struct CreateVolumeView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general = "General"
        case options = "Options"

        var id: String { rawValue }
    }

    @Environment(VolumeManager.self) private var volumeManager
    @Environment(\.dismiss) private var dismiss

    @SwiftUI.State private var form = VolumeCreateForm()
    @SwiftUI.State private var errorAlert: ErrorAlert?
    @SwiftUI.State private var showProgressView: Bool = false

    // : Tabs
    @SwiftUI.State private var selectedTab: Tab = .general
    @SwiftUI.State private var isLabelsExpanded = true
    @SwiftUI.State private var isOptionsExpanded = true

    var body: some View {
        CreateView(
            title: "Choose options for your new volume",
            errorAlert: $errorAlert,
            isProcessing: showProgressView,
            progressTitle: "Creating volume…",
            width: .createSheetWidth,
            height: .createSheetHeight,
            scrollsContent: true,
            contentPadding: selectedTab == .general ? 20 : 0,
            tabBar: {
                CreateViewTabBar(selection: $selectedTab)
            },
            content: {
                tabContent
            },
            actions: {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("Cancel")
                        .frame(minWidth: .sheetButtonLabelWidth)
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)

                Button {
                    createVolume()
                } label: {
                    Text("Create")
                        .frame(minWidth: .sheetButtonLabelWidth)
                }
                .defaultAction(enabled: !showProgressView && form.isComplete)
            }
        )
        .onDisappear {
            self.showProgressView = false
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .general:
            generalTab
        case .options:
            optionsTab
        }
    }

    private var generalTab: some View {
        FormStack {
            FormRow(
                title: "Name",
                description:
                    "Names start with a letter or number, and may contain only letters, numbers, underscores, periods, and hyphens."
            ) {
                FormField(
                    placeholder: "Ex: volume-1",
                    value: $form.name,
                    filter: EntityName.valid(from:)
                )
            }

            FormRow(
                title: "Size",
                description:
                    "Sets the maximum capacity for the volume. Disk space is used as data is written, not reserved up front."
            ) {
                HStack {
                    TextField(
                        value: $form.size,
                        format: .number,
                        prompt: Text("Size")
                    ) {
                        EmptyView()
                    }
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()

                    FormPicker(
                        placeholder: "Unit",
                        options: [.megabytes, .gigabytes, .terabytes],
                        selection: $form.sizeUnit,
                        fillsAvailableWidth: false
                    )
                }
            }
        }
    }

    private var optionsTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            FormList(
                items: $form.labels,
                title: "Labels",
                isExpanded: $isLabelsExpanded,
                columnTitles: ["Key", "Value"],
                addLabel: "Add Label",
                emptyMessage: "No Labels",
                hasContentBelow: true,
                newItem: { KeyValue() },
                rowFields: { keyValue in
                    [
                        .init(
                            placeholder: "Key",
                            text: keyValue.key,
                            isMonospaced: true
                        ),
                        .init(
                            placeholder: "Value",
                            text: keyValue.value,
                            isMonospaced: true
                        ),
                    ]
                }
            )
            .padding(.horizontal)

            FormList(
                items: $form.options,
                title: "Driver Options",
                isExpanded: $isOptionsExpanded,
                columnTitles: ["Key", "Value"],
                addLabel: "Add Option",
                emptyMessage: "No Options",
                newItem: { KeyValue() },
                rowFields: { keyValue in
                    [
                        .init(
                            placeholder: "Key",
                            text: keyValue.key,
                            isMonospaced: true
                        ),
                        .init(
                            placeholder: "Value",
                            text: keyValue.value,
                            isMonospaced: true
                        ),
                    ]
                }
            )
            .padding(.horizontal)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func createVolume() {
        guard form.isComplete else {
            self.errorAlert = ErrorAlert(
                "The volume needs a name.",
                message: "Enter a name for the volume."
            )
            return
        }

        let form = form

        Task {
            self.showProgressView = true
            self.errorAlert = nil

            do {
                try await volumeManager.create(
                    name: form.trimmedName,
                    labels: form.completeLabels,
                    options: form.completeOptions,
                    sizeInBytes: form.sizeInBytes
                )

                dismiss()
            } catch (let error) {
                self.errorAlert = ErrorAlert(
                    "The volume couldn’t be created.",
                    error: error,
                    showsDetails: false
                )
            }

            self.showProgressView = false
        }
    }
}
