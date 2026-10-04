import ClipboardCore
import Combine
import Foundation

@MainActor
final class QuickPanelViewModel: ObservableObject {
    @Published var searchText = ""
    @Published private(set) var items: [ClipboardItem] = []
    @Published var selectedItemID: UUID?
    @Published var copiedItemID: UUID?
    @Published var errorMessage: String?
    @Published var isShowingSettings = false

    var onDismissRequested: (() -> Void)?
    var onSettingsModalPresentationChanged: ((Bool) -> Void)?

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
                self.reload(resetSearchText: false, preserveSelection: true, clearCopiedFeedback: false)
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

    func reload(
        resetSearchText: Bool = true,
        preserveSelection: Bool = true,
        clearCopiedFeedback: Bool = true
    ) {
        do {
            let previousSelection = preserveSelection ? selectedItemID : nil
            if resetSearchText {
                searchText = ""
            }
            items = try repository.recent(limit: 300)
            if let previousSelection,
               items.contains(where: { $0.id == previousSelection }) {
                selectedItemID = previousSelection
            } else {
                selectedItemID = items.first?.id
            }
            if clearCopiedFeedback {
                copiedItemID = nil
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func prepareForPresentation() {
        isActive = true
        isShowingSettings = false
        reload(resetSearchText: true, preserveSelection: false)
    }

    /// Releases the materialised item list once the panel is dismissed so the
    /// resident app does not retain the history (text content included) at idle.
    func setInactive() {
        guard isActive else { return }
        isActive = false
        isShowingSettings = false
        items = []
        selectedItemID = nil
        copiedItemID = nil
    }

    func moveSelection(offset: Int) {
        let list = filteredItems
        guard !list.isEmpty else { return }

        let currentIndex = list.firstIndex { $0.id == selectedItemID } ?? 0
        let nextIndex = max(0, min(list.count - 1, currentIndex + offset))
        selectedItemID = list[nextIndex].id
    }

    func confirmSelection() {
        guard let selectedItem = filteredItems.first(where: { $0.id == selectedItemID }) else {
            return
        }
        copy(item: selectedItem)
    }

    func copy(item: ClipboardItem) {
        copy(itemID: item.id)
    }

    func togglePin(_ item: ClipboardItem) {
        do {
            try repository.pin(id: item.id, pinned: !item.isPinned)
            reload(resetSearchText: false)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func delete(_ item: ClipboardItem) {
        do {
            try repository.delete(id: item.id)
            reload(resetSearchText: false)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func copy(itemID: UUID) {
        errorMessage = nil
        copiedItemID = itemID

        Task {
            do {
                try await copyService.copyItem(id: itemID)
            } catch {
                copiedItemID = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    func dismissAfterCopyBegan() {
        onDismissRequested?()
    }

    func dismiss() {
        onDismissRequested?()
    }
}
