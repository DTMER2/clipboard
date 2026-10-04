import AppKit
import AVKit
import ClipboardCore
import SwiftUI

enum WelcomeGuideAppearance {
    static let panelHeight: CGFloat = 560
    static let height = panelHeight + QuickPanelAppearance.toolbarHeight + QuickPanelAppearance.spacing
}

struct WelcomeGuideView: View {
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pageIndex = 0
    @State private var isPlaying = true
    @State private var pageDirection: CGFloat = 1
    let onOpenQuickPanel: () -> Void
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void

    private let pages: [GuidePage] = [
        .init(title: "Open your clipboard", detail: "Press ⇧⌘V to open your clipboard history. Select an item and press Return to copy it.", movie: "panel"),
        .init(title: "Temporarily store files", detail: "Hover at the top center of the screen to open temporary storage. Drop files there, then drag them into another app when you need them.", movie: "shelf-edited"),
        .init(title: "Share with AirDrop", detail: "Drag the file you want to share to the top center of the screen to AirDrop it.", movie: "airdrop-edited")
    ]

    private var page: GuidePage { pages[pageIndex] }
    private var isLastPage: Bool { pageIndex == pages.count - 1 }

    var body: some View {
        VStack(spacing: QuickPanelAppearance.spacing) {
            HStack(spacing: QuickPanelAppearance.spacing) {
                HStack {
                    Text("Quick start").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("\(pageIndex + 1) / \(pages.count)").font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .frame(height: QuickPanelAppearance.toolbarHeight)
                .modifier(QuickPanelSurface(shape: Capsule(), solidBackground: .black))
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 15))
                        .frame(width: QuickPanelAppearance.toolbarHeight, height: QuickPanelAppearance.toolbarHeight)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Tutorial")
                .keyboardShortcut(.cancelAction)
                .modifier(QuickPanelSurface(shape: Circle(), solidBackground: .black))
            }

            VStack(alignment: .leading, spacing: 16) {
                ZStack(alignment: .topLeading) {
                    pageContent
                        .id(pageIndex)
                        .transition(pageTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()

                ZStack {
                    HStack(spacing: 6) {
                        ForEach(pages.indices, id: \.self) { index in
                            Circle().fill(.primary.opacity(index == pageIndex ? 0.8 : 0.2))
                                .frame(width: 5, height: 5)
                        }
                    }
                    .accessibilityHidden(true)

                    HStack {
                        Button { goToPage(pageIndex - 1) } label: {
                            Image(systemName: "arrow.left").frame(width: 36, height: 36)
                                .background(.primary.opacity(0.08), in: Circle())
                        }
                        .disabled(pageIndex == 0)
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .accessibilityLabel("Previous Page")

                        Spacer()
                        Button {
                            if isLastPage { onOpenQuickPanel() }
                            else { goToPage(pageIndex + 1) }
                        } label: {
                            if isLastPage {
                                HStack(spacing: 8) {
                                    Text("Get Started")
                                    Image(systemName: "checkmark")
                                }
                                .padding(.horizontal, 16)
                                .frame(height: 36)
                                .background(Color.accentColor, in: Capsule())
                                .foregroundStyle(.white)
                            } else {
                                Image(systemName: "arrow.right").frame(width: 36, height: 36)
                                    .background(.primary.opacity(0.08), in: Circle())
                            }
                        }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .accessibilityLabel(LocalizedStringKey(isLastPage ? "Get Started" : "Next"))
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .buttonStyle(.plain)
            }
            .padding(24)
            .frame(width: QuickPanelAppearance.width, height: WelcomeGuideAppearance.panelHeight)
            .modifier(QuickPanelSurface(shape: RoundedRectangle(cornerRadius: QuickPanelAppearance.cornerRadius, style: .continuous), solidBackground: .black))
        }
        .frame(width: QuickPanelAppearance.width, height: WelcomeGuideAppearance.height)
        .environment(\.locale, settings.interfaceLanguage.locale)
        .environment(\.colorScheme, .dark)
        .environment(\.appearsActive, true)
        .tint(Color(nsColor: settings.accentColor))
        .accentColor(Color(nsColor: settings.accentColor))
        .onAppear { isPlaying = !reduceMotion }
        .onChange(of: reduceMotion) { _, value in isPlaying = !value }
    }

    private var pageContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(LocalizedStringKey(page.title))
                .font(.system(size: 23, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            TutorialMovieView(name: page.movie, isPlaying: isPlaying)
                .frame(height: 258)
                .background(.black.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay {
                    Button { isPlaying.toggle() } label: {
                        ZStack {
                            Color.clear
                            if !isPlaying {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 20))
                                    .frame(width: 48, height: 48)
                                    .background(.black.opacity(0.5), in: Circle())
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(LocalizedStringKey(isPlaying ? "Pause demo" : "Play demo"))
                }

            Text(LocalizedStringKey(page.detail))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .offset(x: pageDirection * 24).combined(with: .opacity),
            removal: .offset(x: -pageDirection * 24).combined(with: .opacity)
        )
    }

    private func goToPage(_ index: Int) {
        guard pages.indices.contains(index), index != pageIndex else { return }
        pageDirection = index > pageIndex ? 1 : -1
        withAnimation(.easeInOut(duration: reduceMotion ? 0.12 : 0.24)) {
            pageIndex = index
            isPlaying = !reduceMotion
        }
    }
}

private struct GuidePage {
    let title: String
    let detail: String
    let movie: String
}

private struct TutorialMovieView: NSViewRepresentable {
    let name: String
    let isPlaying: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        context.coordinator.load(name: name, into: view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if isPlaying { view.player?.play() } else { view.player?.pause() }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        view.player?.pause()
        coordinator.looper?.disableLooping()
        view.player = nil
    }

    @MainActor
    final class Coordinator {
        var looper: AVPlayerLooper?

        func load(name: String, into view: AVPlayerView) {
            guard let url = Bundle.main.url(forResource: name, withExtension: "m4v", subdirectory: "TutorialVideos") else { return }
            let player = AVQueuePlayer()
            player.isMuted = true
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            view.player = player
        }
    }
}
