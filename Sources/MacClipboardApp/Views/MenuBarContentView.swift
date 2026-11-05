import ClipboardCore
import SwiftUI

struct MenuBarContentView: View {
    @ObservedObject var viewModel: ClipboardListViewModel
    let onOpenQuickPanel: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Search clipboard", text: $viewModel.searchText)
                    .textFieldStyle(.roundedBorder)

                Button("Quick Panel", action: onOpenQuickPanel)
                    .buttonStyle(.bordered)

                Button("Settings", action: onOpenSettings)
                    .buttonStyle(.bordered)
            }

            List(viewModel.filteredItems, id: \.id) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.isFolder ? "folder" : iconName(for: item.kind))
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.previewText)
                            .lineLimit(1)
                        if let source = item.sourceAppBundleID {
                            Text(source)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    Button {
                        viewModel.togglePin(item)
                    } label: {
                        Image(systemName: item.isPinned ? "pin.fill" : "pin")
                    }
                    .buttonStyle(.plain)

                    Button {
                        viewModel.copy(item)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.plain)

                    Button(role: .destructive) {
                        viewModel.delete(item)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 260)

            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(12)
        .frame(width: 460, height: 380)
        .onAppear {
            viewModel.setActive(true)
        }
        .onDisappear {
            viewModel.setActive(false)
        }
    }

    private func iconName(for kind: ClipboardItemKind) -> String {
        switch kind {
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .file: return "doc"
        }
    }
}
