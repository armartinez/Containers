//
//  SuggestionTextField.swift
//  Containers
//
//  Created by Axel Martinez on 01/08/2026.
//

import SwiftUI

/// A text field that suggests completions for its text once typing stops, while it has focus.
struct SuggestionTextField: View {
    private static let debounce: Duration = .milliseconds(300)

    @Binding var text: String
    let prompt: Text
    let isFocused: FocusState<Bool>.Binding
    let fetch: @Sendable (String) async throws -> [String]

    @State private var suggestions: [String] = []
    @State private var isLoading = false

    /// Set when the last lookup failed, as opposed to matching nothing.
    @State private var failure: String?

    @State private var cache = SuggestionCache()

    var body: some View {
        TextField(text: pickingBinding, prompt: prompt) {
            EmptyView()
        }
        .labelsHidden()
        .focused(isFocused)
        .overlay(alignment: .trailing) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 6)
            } else if let failure {
                // An empty menu otherwise reads as "nothing matched".
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(failure)
                    .padding(.trailing, 6)
                    .accessibilityLabel(failure)
            }
        }
        .textInputSuggestions {
            ForEach(suggestions, id: \.self) { suggestion in
                Text(suggestion)
                    .textInputCompletion(suggestion)
            }
        }
        // A new text cancels the lookup for the previous one.
        .task(id: text, lookUp)
    }

    /// The text, noticing a pick of the suggestion it already holds: the field writes it back unchanged, which
    /// neither `task(id:)` nor `onChange` sees, so the menu is closed here.
    private var pickingBinding: Binding<String> {
        Binding {
            text
        } set: { newText in
            if newText == text, suggestions.contains(newText) {
                suggestions = []
            }

            text = newText
        }
    }

    private func lookUp() async {
        // Picking a suggestion sets the text to it, and looking that up would open the menu again.
        // Losing focus clears nothing, since the system hides the menu, and picking can move focus.
        guard isFocused.wrappedValue, !text.isEmpty, !suggestions.contains(text) else {
            suggestions = []
            failure = nil
            isLoading = false
            return
        }

        do {
            try await Task.sleep(for: Self.debounce)
        } catch {
            return
        }

        if let cached = cache.values(for: text) {
            suggestions = cached
            failure = nil
            isLoading = false
            return
        }

        isLoading = true

        do {
            let results = try await fetch(text)

            // URL loading reports cancellation as its own error, or not at all.
            guard !Task.isCancelled else { return }

            cache.store(results, for: text)
            suggestions = results
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }

            // Not cached, so retyping retries.
            suggestions = []
            failure = error.localizedDescription
        }

        isLoading = false
    }
}

/// Lets backspacing answer from memory instead of the network.
private struct SuggestionCache {
    private struct Entry {
        let values: [String]
        let stored: ContinuousClock.Instant
    }

    private let ttl: Duration = .seconds(120)
    private let limit = 32

    private var entries: [String: Entry] = [:]

    func values(for text: String) -> [String]? {
        guard let entry = entries[text],
            entry.stored.duration(to: ContinuousClock.now) < ttl
        else {
            return nil
        }

        return entry.values
    }

    mutating func store(_ values: [String], for text: String) {
        entries[text] = Entry(values: values, stored: ContinuousClock.now)

        guard entries.count > limit else {
            return
        }

        // Expired entries first, then the oldest.
        let now = ContinuousClock.now
        entries = entries.filter { $0.value.stored.duration(to: now) < ttl }

        guard entries.count > limit else {
            return
        }

        let excess =
            entries
            .sorted { $0.value.stored < $1.value.stored }
            .prefix(entries.count - limit)

        for entry in excess {
            entries[entry.key] = nil
        }
    }
}
