import SwiftUI
import OGPlayerCore
import OGPlayerUI

/// Set for the "Up next" card, the style is the skip button's too.
private let brandedCard = OGCardStyle(
    backgroundColor: Ink.accent,
    font: .system(size: 14, weight: .semibold),
    textColor: Color(red: 0x13 / 255, green: 0x13 / 255, blue: 0x13 / 255),
    cornerRadius: 24,
    paddingHorizontal: 18,
    slot: .bottomLeading
)

/// Skip intro & chapters: one list of markers on the media item gives the
/// viewer a button to skip the intro and the credits, a gap in the seek bar
/// where a chapter starts, and the chapter's title in the seek preview.
struct SkipIntroDemo: View {
    @StateObject private var player = OGPlayer()
    @StateObject private var log = EventLogState()
    @State private var isFullscreen = false
    @State private var mode = Mode.standard
    @State private var logger: EventLogger?

    private enum Mode: String, CaseIterable, Identifiable {
        case standard = "Default"
        case branded = "Branded"
        case off = "Off"
        var id: String { rawValue }

        var explainer: String {
            switch self {
            case .standard:
                return "\"Skip intro\" stays for 10 seconds, then comes back with the controls. "
                    + "Drag along the seek bar to see the chapters. The credits can be skipped "
                    + "too, and near the end the \"Up next\" card leads to the second episode. "
                    + "Both episodes are Tears of Steel."
            case .branded:
                return "The skip button and the \"Up next\" card in a look of your own: "
                    + "here a yellow pill on the left."
            case .off:
                return "No skip button and no chapters, just the plain seek bar. The "
                    + "\"Up next\" card still shows near the end."
            }
        }
    }

    private var config: OGUIConfig {
        var c = OGUIConfig()
        switch mode {
        case .standard:
            break
        case .branded:
            c.upNextStyle = brandedCard
        case .off:
            c.showSkipButton = false
            c.showChapters = false
        }
        return c
    }

    var body: some View {
        // ONE OGPlayerView resized by the fullscreen state (as in AdsDemo).
        GeometryReader { geo in
            VStack(spacing: 0) {
                OGPlayerView(player: player, isFullscreen: $isFullscreen, config: config,
                             autoFullscreenOnRotate: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: isFullscreen ? geo.size.height : geo.size.width * 9 / 16)
                if !isFullscreen {
                    controls
                    EventLogView(log: log).frame(maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.background.ignoresSafeArea())
        .toolbar(isFullscreen ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(isFullscreen)
        .persistentSystemOverlays(isFullscreen ? .hidden : .automatic)
        .onChange(of: isFullscreen) { _, fs in OrientationLock.apply(fs ? .landscape : .portrait) }
        .onAppear {
            OrientationLock.apply(.all)
            if logger == nil { logger = attachEventLogging(player, to: log, includeProgress: false) }
            if player.currentItem == nil { player.loadPlaylist(skipIntroEpisodes) }
        }
        .onDisappear { player.pause(); OrientationLock.apply(.portrait) }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(Mode.allCases) { m in
                    chip(m.rawValue, selected: mode == m) { mode = m }
                }
            }
            Text(mode.explainer)
                .font(.system(size: 12)).foregroundStyle(Ink.description)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private func chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.black : Ink.title)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(selected ? Ink.accent : Ink.rowSurface, in: Capsule())
                .overlay(Capsule().stroke(Ink.rowBorder, lineWidth: selected ? 0 : 1))
        }
        .buttonStyle(.plain)
    }
}
