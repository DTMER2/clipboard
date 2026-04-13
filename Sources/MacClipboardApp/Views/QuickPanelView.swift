import Carbon.HIToolbox
import ClipboardCore
import SwiftUI

struct QuickPanelView: View {
    @ObservedObject var viewModel: QuickPanelViewModel
    @ObservedObject var settings: AppSettings
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(spacing: 12) {
            searchBar

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(viewModel.filteredItems, id: \.id) { item in
                            row(for: item)
                                .id(item.id)
                        }
                    }
                }
                .frame(minHeight: 280)
                .onChange(of: viewModel.selectedItemID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.14)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
                .onAppear {
                    guard let id = viewModel.selectedItemID else { return }
                    proxy.scrollTo(id, anchor: .center)
                }
            }

            HStack(spacing: 10) {
                Text("Click item to copy")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.62))
                Spacer()
                if let error = viewModel.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(14)
        .frame(width: 520, height: 430)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.96),
                            Color(red: 0.05, green: 0.06, blue: 0.08).opacity(0.98)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.22), value: viewModel.copiedItemID)
        .onChange(of: viewModel.copiedItemID) { _, copiedID in
            guard copiedID != nil else { return }
            viewModel.dismissAfterCopyBegan()
        }
        .onAppear {
            viewModel.reload()
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onMoveCommand { direction in
            switch direction {
            case .up:
                viewModel.moveSelection(offset: -1)
            case .down:
                viewModel.moveSelection(offset: 1)
            default:
                break
            }
        }
        .onExitCommand {
            viewModel.dismiss()
        }
        .onSubmit {
            viewModel.confirmSelection()
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.white.opacity(0.78))
            TextField("Filter clipboard", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .foregroundStyle(.white.opacity(0.94))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.44))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func row(for item: ClipboardItem) -> some View {
        let isCopied = viewModel.copiedItemID == item.id
        let isSelected = viewModel.selectedItemID == item.id
        let backgroundFill = rowBackgroundFill(isCopied: isCopied, isSelected: isSelected)

        Button {
            viewModel.selectedItemID = item.id
            viewModel.copy(item: item)
        } label: {
            HStack(spacing: 8) {
                if isCopied {
                    Image(systemName: "checkmark.circle.fill")
                        .frame(width: 16)
                        .foregroundStyle(.green)
                    Text("Copied!")
                        .fontWeight(.semibold)
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Image(systemName: iconName(for: item.kind))
                        .frame(width: 16)
                        .foregroundStyle(.white.opacity(0.78))
                    Text(item.previewText)
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.94))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(backgroundFill)
            )
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .disabled(viewModel.copiedItemID != nil)
    }

    private func rowBackgroundFill(isCopied: Bool, isSelected: Bool) -> Color {
        if isCopied {
            return Color.green.opacity(0.2)
        }
        if isSelected {
            return Color.accentColor.opacity(0.34)
        }
        return Color.white.opacity(0.08)
    }

    private func iconName(for kind: ClipboardItemKind) -> String {
        switch kind {
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .file: return "doc"
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if viewModel.copiedItemID != nil {
                return nil
            }

            let bindings = settings.quickPanelKeyBindings
            if matches(event, binding: bindings.moveUp) {
                viewModel.moveSelection(offset: -1)
                return nil
            }
            if matches(event, binding: bindings.moveDown) {
                viewModel.moveSelection(offset: 1)
                return nil
            }
            if matches(event, binding: bindings.confirmCopy) {
                viewModel.confirmSelection()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func matches(_ event: NSEvent, binding: QuickPanelKeyConfiguration) -> Bool {
        UInt32(event.keyCode) == binding.keyCode && carbonModifiers(from: event.modifierFlags) == binding.carbonModifiers
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        return value
    }
}
