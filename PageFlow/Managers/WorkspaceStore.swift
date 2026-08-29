//
//  WorkspaceStore.swift
//  PageFlow
//
//  Persists the open PDF tabs across app launches.
//

import Foundation
import os.log

struct SavedWorkspaceTab: Codable {
    let url: URL
    let securityScopedBookmarkData: Data?
}

struct SavedWorkspace: Codable {
    let tabs: [SavedWorkspaceTab]
    let activeURL: URL?
}

struct ResolvedWorkspaceTab {
    let url: URL
    let isSecurityScoped: Bool
}

struct ResolvedWorkspace {
    let tabs: [ResolvedWorkspaceTab]
    let activeTabIndex: Int
}

@MainActor
final class WorkspaceStore {
    static let shared = WorkspaceStore()

    private let defaults: UserDefaults
    private let logger = Logger(
        subsystem: "com.raccoontechnologies.PageFlow",
        category: "WorkspaceStore"
    )
    private let workspaceKey = "savedWorkspace"

    // Prevent restoration from happening again for Cmd+N windows,
    // tear-off windows, or repeated onAppear calls.
    private var didAttemptLaunchRestore = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func save(from tabManager: TabManager) {
        let documentTabs = tabManager.tabs.compactMap { tab -> SavedWorkspaceTab? in
            guard let url = tab.documentURL else { return nil }

            let canonicalURL = url.pageFlowCanonicalDocumentURL

            return SavedWorkspaceTab(
                url: canonicalURL,
                securityScopedBookmarkData: bookmarkData(for: canonicalURL)
            )
        }

        guard !documentTabs.isEmpty else {
            clear()
            return
        }

        let workspace = SavedWorkspace(
            tabs: documentTabs,
            activeURL: tabManager.activeTab?.documentURL?.pageFlowCanonicalDocumentURL
        )

        do {
            let data = try JSONEncoder().encode(workspace)
            defaults.set(data, forKey: workspaceKey)
        } catch {
            logger.error("Failed to save workspace: \(error.localizedDescription)")
        }
    }

    func loadForLaunchOnce() -> ResolvedWorkspace? {
        guard !didAttemptLaunchRestore else {
            return nil
        }

        didAttemptLaunchRestore = true
        return load()
    }

    func clear() {
        defaults.removeObject(forKey: workspaceKey)
    }

    private func load() -> ResolvedWorkspace? {
        guard let data = defaults.data(forKey: workspaceKey) else {
            return nil
        }

        do {
            let workspace = try JSONDecoder().decode(
                SavedWorkspace.self,
                from: data
            )

            let resolvedTabs = workspace.tabs.compactMap(resolve)

            guard !resolvedTabs.isEmpty else {
                clear()
                return nil
            }

            let activeURL = workspace.activeURL?.pageFlowCanonicalDocumentURL

            let activeTabIndex = resolvedTabs.firstIndex {
                $0.url.pageFlowCanonicalDocumentURL == activeURL
            } ?? 0

            return ResolvedWorkspace(
                tabs: resolvedTabs,
                activeTabIndex: activeTabIndex
            )
        } catch {
            logger.error("Failed to load workspace: \(error.localizedDescription)")
            return nil
        }
    }

    private func resolve(_ tab: SavedWorkspaceTab) -> ResolvedWorkspaceTab? {
        if let bookmarkData = tab.securityScopedBookmarkData {
            do {
                var isStale = false

                let url = try URL(
                    resolvingBookmarkData: bookmarkData,
                    options: [.withSecurityScope, .withoutUI],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ).pageFlowCanonicalDocumentURL

                guard FileManager.default.fileExists(atPath: url.path) else {
                    return nil
                }

                return ResolvedWorkspaceTab(
                    url: url,
                    isSecurityScoped: true
                )
            } catch {
                logger.error(
                    "Failed to resolve workspace bookmark: \(error.localizedDescription)"
                )
                return nil
            }
        }

        let url = tab.url.pageFlowCanonicalDocumentURL

        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }

        return ResolvedWorkspaceTab(
            url: url,
            isSecurityScoped: false
        )
    }

    private func bookmarkData(for url: URL) -> Data? {
        guard url.isFileURL else {
            return nil
        }

        do {
            return try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            logger.error(
                "Failed to create workspace bookmark: \(error.localizedDescription)"
            )
            return nil
        }
    }
}
