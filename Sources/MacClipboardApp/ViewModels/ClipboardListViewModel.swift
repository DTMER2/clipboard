import ClipboardCore
import Combine
import Foundation

@MainActor
final class ClipboardListViewModel: ObservableObject {
    @Published var searchText = ""
    @Published private(set) var items: [ClipboardItem] = []
    @Published var errorMessage: String?

    private let repository: ClipboardRepositoryProtocol
    private let copyService: CopyServiceProtocol
    private var repositoryChangesCancellable: AnyCancellable?
    private var isActive = false

    init(repository: ClipboardRepositoryProtocol, copyService: CopyServiceProtocol) {
        self.repository = repository
        self.copyService = copyService
        repositoryChangesCancellable = NotificationCenter.default
            .publisher(for: .clipboardRepositoryDidChange, object: repository as AnyObject)
            .sink { [weak self] _ in
                guard let self, self.isActive else { return }
                self.refresh()
            }
    }

    /// Keeps the fetched item list materialised only while the menu UI is visible.
    /// When hidden, the array is released so this resident app does not retain the
    /// full history (text content included) at idle.
    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        if active {
            refresh()
        } else {
            items = []
        }
    }

    var filteredItems: [ClipboardItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return items
        }
        return items.filter {
            $0.previewText.localizedCaseInsensitiveContains(query)
                || ($0.sourceAppBundleID?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    func refresh() {
        do {
            items = try repository.recent(limit: 300)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func copy(_ item: ClipboardItem) {
        Task {
            do {
                try await copyService.copyItem(id: item.id)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func togglePin(_ item: ClipboardItem) {
        do {
            try repository.pin(id: item.id, pinned: !item.isPinned)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func delete(_ item: ClipboardItem) {
        do {
            try repository.delete(id: item.id)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
