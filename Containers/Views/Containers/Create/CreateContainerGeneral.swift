//
//  CreateContainerGeneralTab.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/22.
//

import Containerization
import ContainersCore
import SwiftUI

struct CreateContainerGeneral: View {
    let mode: CreateContainerView.Mode
    let localImages: [ImageDescription]

    @Binding var form: ContainerCreateForm

    @SwiftUI.State private var showsImagePicker = false

    var body: some View {
        FormStack {
            imageRow

            FormRow(
                title: "Name",
                description:
                    "Leave empty to generate a unique name automatically. Names start with a letter or number, and may contain only letters, numbers, underscores, periods, and hyphens."
            ) {
                FormField(
                    placeholder: "my-container",
                    value: $form.options.name,
                    filter: EntityName.valid(from:)
                )
            }
        }
        .sheet(isPresented: $showsImagePicker) {
            ItemPicker(
                title: "Choose Image",
                actionTitle: "Choose",
                items: localImages.map {
                    Item(id: $0.digest, label: $0.reference)
                },
                onSelect: { form.imageReference = $0.label }
            )
        }
    }

    @ViewBuilder
    private var imageRow: some View {
        if mode == .run {
            FormRow(title: "Image") {
                Text(form.imageReference)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        } else {
            FormRow(title: "Image") {
                FormPicker(
                    placeholder: "Select image…",
                    options: localImages.map(\.reference),
                    selection: $form.imageReference,
                    actionTitle: "Other…",
                    onAction: { showsImagePicker = true }
                )
            }
        }
    }
}
