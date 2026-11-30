//
//  HelpSidebar.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/29.
//

import SwiftUI

/// The documentation's pages under their headings, as Xcode's documentation window lists topics, or the pages that
/// match a search.
struct HelpSidebar: View {
    let contents: HelpContents?
    let query: String

    @Binding var selection: String?

    @State private var expanded: Set<String> = []

    var body: some View {
        if let contents {
            List(selection: $selection) {
                if query.isEmpty {
                    ForEach(contents.sections) { section in
                        if !section.title.isEmpty {
                            HelpHeadingRow(title: section.title)
                        }

                        ForEach(section.topics) { topic in
                            HelpTopicRows(topic: topic, expanded: $expanded)
                        }
                    }
                } else {
                    ForEach(matches(in: contents)) { topic in
                        HelpTopicRow(topic: topic)
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if !query.isEmpty, matches(in: contents).isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            // A page reached from a link, or Back and Forward, may be inside a collapsed group.
            .onChange(of: selection, initial: true) {
                if let selection {
                    expanded.formUnion(contents.ancestors(of: selection).map(\.id))
                }
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func matches(in contents: HelpContents) -> [HelpTopic] {
        contents.pages.filter { $0.title.localizedStandardContains(query) }
    }
}

/// A topic, and the pages under it in a group that opens to show them.
private struct HelpTopicRows: View {
    let topic: HelpTopic

    @Binding var expanded: Set<String>

    var body: some View {
        if let subtopics = topic.subtopics {
            DisclosureGroup(isExpanded: $expanded.contains(topic.id)) {
                ForEach(subtopics) { subtopic in
                    HelpTopicRows(topic: subtopic, expanded: $expanded)
                }
            } label: {
                HelpTopicRow(topic: topic)
            }
        } else {
            HelpTopicRow(topic: topic)
        }
    }
}

/// A page, its icon in the secondary colour as Xcode shows them, rather than the accent colour.
private struct HelpTopicRow: View {
    let topic: HelpTopic

    var body: some View {
        Label {
            Text(topic.title)
        } icon: {
            Image(systemName: topic.symbol)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .help(topic.title)
        // A non-optional tag, which the optional selection matches; an optional one wouldn't.
        .tag(topic.id)
    }
}

/// A heading among the pages, as Xcode shows a group of topics: in line with them, rather than as a section header.
private struct HelpHeadingRow: View {
    let title: String

    var body: some View {
        Text(title)
            .fontWeight(.semibold)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .selectionDisabled()
    }
}

extension Binding where Value == Set<String> {
    /// Whether the set holds `element`, as a toggle sets it.
    fileprivate func contains(_ element: String) -> Binding<Bool> {
        Binding<Bool>(
            get: { wrappedValue.contains(element) },
            set: { isIncluded in
                if isIncluded {
                    wrappedValue.insert(element)
                } else {
                    wrappedValue.remove(element)
                }
            }
        )
    }
}
