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

    init(repository: ClipboardRepositoryProtocol, copyService: CopyServiceProtocol) {
        self.repository = repository
        self.copyService = copyService
        repositoryChangesCancellable = NotificationCenter.default
            .publisher(for: .clipboardRepositoryDidChange, object: repository as AnyObject)
            .sink { [weak self] _ in
                self?.refresh()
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
