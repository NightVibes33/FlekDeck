//
//  AppRepository.swift
//  LiveContainerSwiftUI
//
//  Created by Alexander Grigoryev on 27.01.2026.
//

import Foundation


struct AppRepository: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let iconUrl: String
    let sourceURL: String
    var isSelected: Bool

    init(name: String, iconUrl: String, sourceURL: String, isSelected: Bool) {
        self.id = UUID()
        self.name = name
        self.iconUrl = iconUrl
        self.sourceURL = sourceURL
        self.isSelected = isSelected
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        iconUrl = try c.decode(String.self, forKey: .iconUrl)
        sourceURL = try c.decode(String.self, forKey: .sourceURL)
        isSelected = try c.decodeIfPresent(Bool.self, forKey: .isSelected) ?? false
    }

    /// Host and scheme are case-insensitive; paths and queries are not.
    static func sourceKey(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var c = URLComponents(string: value), let host = c.host else { return value }
        c.scheme = c.scheme?.lowercased()
        c.host = host.lowercased()
        c.fragment = nil
        if (c.scheme == "https" && c.port == 443) || (c.scheme == "http" && c.port == 80) { c.port = nil }
        if c.path == "/" { c.path = "" }
        return c.string ?? value
    }
}

extension AppRepository {
    /// Stable identity for a source across reloads and decoded UUID changes.
    var stableID: String { Self.sourceKey(sourceURL) }

    static func readManifest(at url: URL) async throws -> AppRepository {
        let data = try await FlekCatalogMetadata.metadata(at: url)
        return try await Task.detached(priority: .utility) {
            let parsed = try JSONDecoder().decode(RepoResponse.self, from: data)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let array = object?["apps"] as? [Any], array.isEmpty || !parsed.apps.isEmpty else {
                throw URLError(.cannotParseResponse)
            }
            let title = (object?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let icon = (object?["iconURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let metadata = object?["META"] as? [String: Any]
            return AppRepository(name: title.flatMap { $0.isEmpty ? nil : $0 } ?? url.host ?? url.absoluteString,
                                 iconUrl: icon.isEmpty ? (metadata?["repoIcon"] as? String ?? "") : icon,
                                 sourceURL: url.absoluteString, isSelected: false)
        }.value
    }
}
