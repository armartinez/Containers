//
//  CreateContainerView+Mode.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/22.
//

import Foundation

extension CreateContainerView {
    enum Mode {
        case create
        case run

        var title: String {
            switch self {
            case .create:
                "Choose options for your new container"
            case .run:
                "Choose how you want to run this image"
            }
        }

        var progressTitle: String {
            switch self {
            case .create:
                "Creating container…"
            case .run:
                "Running container…"
            }
        }

        var buttonTitle: String {
            switch self {
            case .create:
                "Create"
            case .run:
                "Run"
            }
        }

        var failureTitle: String {
            switch self {
            case .create:
                "The container couldn’t be created."
            case .run:
                "The container couldn’t be started."
            }
        }
    }

    enum Tab: String, CaseIterable, Identifiable {
        case general = "General"
        case process = "Process"
        case management = "Management"

        var id: String { rawValue }
    }
}
