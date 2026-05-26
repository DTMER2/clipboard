import AppKit
import SwiftUI

struct WelcomeGuideView: View {
    let onOpenQuickPanel: () -> Void
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void

    private let essentials: [GuideItem] = [
        GuideItem(
            symbolName: "list.clipboard.fill",
            title: "Clipboard history",
            detail: "Copies text, images, and files into a local history. Unpinned items are kept up to 100 entries, and consecutive duplicates are merged."
        ),
        GuideItem(
            symbolName: "command",
            title: "Quick panel",
            detail: "Press Command + Shift + V to search recent items, move with Up and Down, copy with Enter, and close with Escape."
        ),
        GuideItem(
            symbolName: "menubar.rectangle",
            title: "Menu bar list",
            detail: "Open MacClipboard from the menu bar to search, copy, pin, delete, clear history, open settings, or quit."
        ),
        GuideItem(
            symbolName: "pin.fill",
            title: "Pinned items",
            detail: "Pin important snippets so they stay available even when regular history is trimmed."
        )
    ]

    private let automation: [GuideItem] = [
        GuideItem(
            symbolName: "magnifyingglass",
            title: "Google search",
            detail: "Press Control + Option + S to search the currently selected text in Google Chrome. Accessibility permission is required."
        ),
        GuideItem(
            symbolName: "bubble.left.and.text.bubble.right.fill",
            title: "Local LLM translation",
            detail: "Press Control + Option + G to translate selected text with an OpenAI-compatible local server, or choose a model folder for on-demand MLX startup."
        ),
        GuideItem(
            symbolName: "cpu",
            title: "On-demand model startup",
            detail: "When the base URL is empty, MacClipboard checks common local endpoints first, then starts its managed localhost server only when translation is requested."
        ),
        GuideItem(
            symbolName: "clock.arrow.circlepath",
            title: "Idle unload",
            detail: "Choose how long the local model stays loaded after use: 1, 3, 5, 10, or 15 minutes."
        )
    ]

    private let controlsAndPrivacy: [GuideItem] = [
        GuideItem(
            symbolName: "keyboard.fill",
            title: "Custom shortcuts",
            detail: "Record global shortcuts for the quick panel, Google search, translation, and the quick panel navigation keys."
        ),
        GuideItem(
            symbolName: "paintbrush.pointed.fill",
            title: "Text formatting",
            detail: "Paste saved text as plain text by default, or preserve original formatting when that is useful."
        ),
        GuideItem(
            symbolName: "nosign.app.fill",
            title: "Excluded apps",
            detail: "Choose apps whose clipboard contents should not be captured, or add their bundle IDs manually."
        ),
        GuideItem(
            symbolName: "widget.small.badge.plus",
            title: "Widget",
            detail: "The widget shows the latest shared snapshot and can send a copy request back to the app."
        ),
        GuideItem(
            symbolName: "lock.shield.fill",
            title: "Local privacy",
            detail: "History is stored locally in the app group container. Model folders are accessed through user-selected security-scoped bookmarks."
        ),
        GuideItem(
            symbolName: "trash.fill",
            title: "Maintenance",
            detail: "Settings includes clear history, welcome guide, polling speed, and quit controls."
        )
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    guideSection("Core workflow", items: essentials)
                    guideSection("Search and translation", items: automation)
                    guideSection("Settings and privacy", items: controlsAndPrivacy)
                }
                .padding(.trailing, 6)
            }

            Divider()

            HStack {
                Button("Close", action: onDismiss)
                    .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Settings") {
                    onOpenSettings()
                }

                Button("Open Quick Panel") {
                    onOpenQuickPanel()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 680, height: 640)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("MacClipboard Tutorial", systemImage: "list.clipboard.fill")
                .font(.title2.weight(.semibold))

            Text("A complete tour of clipboard capture, keyboard workflows, local translation, privacy controls, and maintenance tools.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func guideSection(_ title: String, items: [GuideItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 285), spacing: 12)], spacing: 12) {
                ForEach(items) { item in
                    guideRow(item)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func guideRow(_ item: GuideItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.symbolName)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 22, height: 22)
                .foregroundStyle(Color.accentColor)
                .padding(8)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct GuideItem: Identifiable {
    let id = UUID()
    let symbolName: String
    let title: String
    let detail: String
}
