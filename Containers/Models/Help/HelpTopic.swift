//
//  HelpTopic.swift
//  Containers
//
//  Created by Axel Martinez on 2026/11/29.
//

import Foundation

/// A page of the documentation, or a heading that groups pages, as the website's DocC index lists them.
nonisolated struct HelpTopic: Decodable, Hashable, Identifiable, Sendable {
    let title: String
    let path: String?
    let type: String
    let children: [HelpTopic]?

    var id: String { path ?? "\(type):\(title)" }

    /// The pages under this one, or `nil` when there are none, as an outline expects.
    var subtopics: [HelpTopic]? {
        guard let children, !children.isEmpty else { return nil }

        return children
    }

    var isGroupHeading: Bool { type == "groupMarker" }

    var symbol: String {
        switch type {
        case "module": "book.closed"
        case "collection": "list.bullet"
        default: "doc.text"
        }
    }
}

/// The documentation's table of contents: its overview page, and the pages under it in titled sections.
nonisolated struct HelpContents: Sendable {
    struct Section: Identifiable, Sendable {
        let title: String
        let topics: [HelpTopic]

        var id: String { title }
    }

    let overview: HelpTopic
    let sections: [Section]

    /// Every page, depth first, for search.
    var pages: [HelpTopic] {
        func flattened(_ topics: [HelpTopic]) -> [HelpTopic] {
            topics.flatMap { [$0] + flattened($0.children ?? []) }
        }

        return [overview] + flattened(sections.flatMap(\.topics))
    }

    /// The topics that contain the page at `path`, outermost first, or none if it's at the top level or unknown.
    func ancestors(of path: String) -> [HelpTopic] {
        func search(_ topics: [HelpTopic], trail: [HelpTopic]) -> [HelpTopic]? {
            for topic in topics {
                if topic.path == path { return trail }
                if let found = search(topic.children ?? [], trail: trail + [topic]) { return found }
            }
            return nil
        }

        return search(sections.flatMap(\.topics), trail: []) ?? []
    }

    func contains(path: String) -> Bool {
        pages.contains { $0.path == path }
    }

    /// Reads the index DocC publishes, whose single top-level topic is the overview, with group headings among its
    /// children that start each section.
    init(indexData: Data) throws {
        struct Index: Decodable {
            let interfaceLanguages: [String: [HelpTopic]]
        }

        let index = try JSONDecoder().decode(Index.self, from: indexData)

        guard let overview = index.interfaceLanguages.values.first?.first else {
            throw CocoaError(.coderValueNotFound)
        }

        var sections: [Section] = []
        for topic in overview.children ?? [] {
            if topic.isGroupHeading {
                sections.append(Section(title: topic.title, topics: []))
            } else if let last = sections.popLast() {
                sections.append(Section(title: last.title, topics: last.topics + [topic]))
            } else {
                sections.append(Section(title: "", topics: [topic]))
            }
        }

        self.overview = overview
        self.sections = sections
    }
}
