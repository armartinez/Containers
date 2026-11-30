//
//  CreateContainerProcessTab.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/22.
//

import ContainersCore
import SwiftUI

struct CreateContainerProcess: View {
    @Binding var form: ContainerCreateForm

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FormStack {
                FormRow(
                    title: "Entrypoint",
                    description: "Override the entrypoint of the image."
                ) {
                    FormField(
                        placeholder: "/bin/sh -c \"echo hello\"",
                        value: entryPoint
                    )
                }

                FormRow(title: "Stop signal") {
                    FormField(
                        placeholder: "SIGTERM",
                        value: stopSignal
                    )
                }
            }
            .padding(20)

            Divider()

            FormList(
                items: $form.environments,
                columnTitles: ["Environment Variables", "Value"],
                addLabel: "Add Environment Variable",
                emptyMessage: "No Environment Variables",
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
        }
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: .topLeading
        )
    }

    private var entryPoint: Binding<String> {
        Binding(
            get: { form.options.entryPoint ?? "" },
            set: { form.options.entryPoint = $0.isEmpty ? nil : $0 }
        )
    }

    private var stopSignal: Binding<String> {
        Binding(
            get: { form.configuration.stopSignal ?? "" },
            set: {
                let isBlank = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                form.configuration.stopSignal = isBlank ? nil : $0
            }
        )
    }
}
