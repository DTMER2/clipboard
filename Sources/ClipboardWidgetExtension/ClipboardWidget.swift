import ClipboardCore
import SwiftUI
import WidgetKit

struct ClipboardWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct ClipboardWidgetProvider: TimelineProvider {
    private let snapshotStore = WidgetSnapshotStore()

    func placeholder(in context: Context) -> ClipboardWidgetEntry {
        ClipboardWidgetEntry(
            date: .now,
            snapshot: WidgetSnapshot(
                items: [
                    WidgetSnapshotItem(
                        id: UUID(),
                        kind: .text,
                        previewText: "Sample clipboard item",
                        updatedAt: .now,
                        isPinned: false
                    )
                ]
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (ClipboardWidgetEntry) -> Void) {
        completion(ClipboardWidgetEntry(date: .now, snapshot: snapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ClipboardWidgetEntry>) -> Void) {
        let entry = ClipboardWidgetEntry(date: .now, snapshot: snapshotStore.load())
        let nextRefresh = Calendar.current.date(byAdding: .second, value: 30, to: .now) ?? .now.addingTimeInterval(30)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

struct ClipboardWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ClipboardWidgetProvider.Entry
    @State private var hoveredItemID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if entry.snapshot.items.isEmpty {
                emptyState
            } else {
                ForEach(visibleItems) { item in
                    itemRow(item)
                }
            }

            if let errorMessage = entry.snapshot.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red.opacity(0.9))
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.red.opacity(0.10))
                    )
            }
        }
        .padding(14)
        .animation(.easeOut(duration: 0.12), value: hoveredItemID)
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: [
                    Color(red: 0.96, green: 0.97, blue: 0.99),
                    Color(red: 0.92, green: 0.94, blue: 0.98)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "list.clipboard")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.blue.opacity(0.85))
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.85))
                )

            Text("Clipboard History")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.9))

            Spacer(minLength: 8)

            Text("\(visibleItems.count) items")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var emptyState: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray")
                .foregroundStyle(.secondary)
            Text("No history yet")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.70))
        )
    }

    private func itemRow(_ item: WidgetSnapshotItem) -> some View {
        Button(intent: WidgetCopyIntent(itemID: item.id.uuidString)) {
            HStack(spacing: 9) {
                Image(systemName: iconName(for: item.kind))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(iconColor(for: item.kind))
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.85))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(normalizedPreviewText(item.previewText))
                        .lineLimit(1)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.95))

                    HStack(spacing: 6) {
                        Text(LocalizedStringKey(kindLabel(for: item.kind)))
                        Text(item.updatedAt.formatted(date: .omitted, time: .shortened))
                    }
                    .lineLimit(1)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        hoveredItemID == item.id
                            ? Color.white.opacity(0.95)
                            : Color.white.opacity(0.78)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        hoveredItemID == item.id ? Color.blue.opacity(0.35) : Color.black.opacity(0.10),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { isHovered in
            if isHovered {
                hoveredItemID = item.id
            } else if hoveredItemID == item.id {
                hoveredItemID = nil
            }
        }
    }

    private var maxRows: Int {
        switch family {
        case .systemMedium:
            return 3
        case .systemLarge:
            return AppConstants.widgetDisplayItems
        default:
            return 3
        }
    }

    private var visibleItems: [WidgetSnapshotItem] {
        Array(entry.snapshot.items.prefix(maxRows))
    }

    private func iconName(for kind: ClipboardItemKind) -> String {
        switch kind {
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .file: return "doc"
        }
    }

    private func iconColor(for kind: ClipboardItemKind) -> Color {
        switch kind {
        case .text: return .blue
        case .image: return .purple
        case .file: return .teal
        }
    }

    private func kindLabel(for kind: ClipboardItemKind) -> String {
        switch kind {
        case .text: return "Text"
        case .image: return "Image"
        case .file: return "File"
        }
    }

    private func normalizedPreviewText(_ text: String) -> String {
        let flattened = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        let collapsed = flattened.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? "(empty text)" : collapsed
    }
}

struct ClipboardWidget: Widget {
    let kind: String = "ClipboardWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ClipboardWidgetProvider()) { entry in
            ClipboardWidgetView(entry: entry)
        }
        .configurationDisplayName("Clipboard History")
        .description("Shows the latest clipboard items and lets you copy them again.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

@main
struct ClipboardWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClipboardWidget()
    }
}
