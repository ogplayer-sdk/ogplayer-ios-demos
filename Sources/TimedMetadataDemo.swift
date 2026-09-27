import SwiftUI
import OGPlayerCore
import OGPlayerUI

/// Tears of Steel with timed metadata: ID3 tags in the MPEG-TS segments and
/// EXT-X-DATERANGE tags in the playlists, on a 90 s program.
private let timedMetadataURL = "https://media.ogplayer.tv/tos-metadata/hls-ts/master.m3u8"

/// The DATERANGE CLASS this stream gives its ad break.
private let adBreakClass = "urn:ogplayer:demo:ad-break"

private let timedMetadataBlurb = """
Timed metadata is data carried inside the stream (ID3, DATERANGE), handed to the \
app by onTimedMetadata as the playhead reaches it — the callback an SSAI tracking \
SDK plugs into.
"""

/// Timed metadata: the cues a stream carries on its own timeline arrive
/// through `PlaybackListener.onTimedMetadata(_:)` as the playhead reaches
/// them.
///
/// Under the player, every cue lands in a list, newest first. The
/// "Ad break · 0:10" chip and the tracking beacons are what an SSAI tracking
/// SDK does with that callback, simulated here in demo code: they are driven
/// ONLY by the ad-break cue (`startMs` + `durationMs`) and the playhead
/// position (`onProgress`, plus where a seek lands).
struct TimedMetadataDemo: View {
    @StateObject private var player = OGPlayer()
    @StateObject private var cues = TimedMetadataLog()
    @State private var isFullscreen = false
    @State private var logger: EventLogger?

    /// One audio rendition and no subtitles: the buttons that would open
    /// empty menus are hidden.
    private var config: OGUIConfig {
        var c = OGUIConfig()
        c.showSubtitleButton = false
        c.showAudioTrackButton = false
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
                    .overlay(alignment: .topLeading) {
                        if let chip = cues.adChipText { AdBreakChip(text: chip) }
                    }
                if !isFullscreen {
                    Text(timedMetadataBlurb)
                        .font(.system(size: 12)).foregroundStyle(Ink.description)
                        .padding(16)
                    CueListView(cues: cues)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    EventLogView(log: cues.eventLog)
                        .frame(maxWidth: .infinity)
                        .frame(height: geo.size.height * 0.24)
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
            if logger == nil {
                logger = attachEventLogging(player, to: cues.eventLog, includeProgress: false)
                player.addListener(cues)
            }
            if player.currentItem == nil,
               let item = OGMediaItem(urlString: timedMetadataURL, title: "Timed metadata") {
                cues.eventLog.add("— loading HLS TS —")
                player.load(item, autoplay: true)
            }
        }
        .onDisappear { player.pause(); OrientationLock.apply(.portrait) }
    }
}

/// "Ad break · 0:07" over the player while the playhead is inside the break.
private struct AdBreakChip: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Ink.accent, in: RoundedRectangle(cornerRadius: 4))
            .padding(12)
            // A label, not a control: taps reach the player's chrome below.
            .allowsHitTesting(false)
    }
}

private struct CueListView: View {
    @ObservedObject var cues: TimedMetadataLog

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if cues.rows.isEmpty {
                        Text("Cues appear here as the playhead reaches them.")
                            .font(.system(size: 12)).foregroundStyle(Ink.description)
                    }
                    ForEach(cues.rows) { row in
                        CueRowView(row: row).id(row.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            // Newest first: keep the head in view as rows arrive.
            .onChange(of: cues.rows.first?.id) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .top) }
            }
        }
    }
}

private struct CueRowView: View {
    let row: TimedMetadataLog.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(formatPosition(row.atMs))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Ink.description)
                Text(row.kind)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(row.kindColor)
                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                    .background(Ink.tagBg, in: RoundedRectangle(cornerRadius: 4))
                if let duration = row.durationMs {
                    Text(String(format: "%.1f s", Double(duration) / 1000))
                        .font(.system(size: 11)).foregroundStyle(Ink.description)
                }
            }
            Text(row.details)
                .font(.system(size: 13))
                .foregroundStyle(Ink.title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The cue list plus a simulated SSAI tracker: it watches for ad-break cues —
/// a DATERANGE of CLASS `urn:ogplayer:demo:ad-break`, or any cue carrying
/// SCTE-35 (an `SCTE35-OUT` attribute, an `urn:scte:scte35…` EMSG scheme) —
/// and fires start / quartile / complete beacons as the playhead crosses
/// them. Overlapping carriers of the same break count as one break.
@MainActor
final class TimedMetadataLog: ObservableObject, PlaybackListener {

    struct Row: Identifiable {
        let id: Int
        let atMs: Int64
        let kind: String
        let kindColor: Color
        let durationMs: Int64?
        let details: String
    }

    private enum Beacon: CaseIterable {
        case start, firstQuartile, midpoint, thirdQuartile, complete

        var label: String {
            switch self {
            case .start: return "start"
            case .firstQuartile: return "first quartile"
            case .midpoint: return "midpoint"
            case .thirdQuartile: return "third quartile"
            case .complete: return "complete"
            }
        }

        var fraction: Double {
            switch self {
            case .start: return 0
            case .firstQuartile: return 0.25
            case .midpoint: return 0.5
            case .thirdQuartile: return 0.75
            case .complete: return 1
            }
        }
    }

    private final class AdBreak {
        let startMs: Int64
        let endMs: Int64
        let label: String
        /// The seek pass the break was last announced in.
        var pass = -1
        /// Playhead position the beacons were last evaluated at.
        var cursorMs: Int64 = 0
        var fired: Set<Beacon> = []

        init(startMs: Int64, endMs: Int64, label: String) {
            self.startMs = startMs
            self.endMs = endMs
            self.label = label
        }
    }

    let eventLog = EventLogState()
    /// Newest first.
    @Published private(set) var rows: [Row] = []
    @Published private var positionMs: Int64 = 0
    @Published private var breaks: [AdBreak] = []
    private var nextRowId = 0
    /// Every seek starts a new pass: a break announced again after it is a new impression.
    private var pass = 0
    private var seeking = false

    /// The chip text while the playhead is inside an ad break, else nil.
    var adChipText: String? {
        let pos = positionMs
        guard let brk = breaks.first(where: { pos >= $0.startMs && pos < $0.endMs }) else { return nil }
        let remaining = (brk.endMs - pos + 999) / 1000
        return String(format: "Ad break · %lld:%02lld", remaining / 60, remaining % 60)
    }

    // MARK: PlaybackListener

    func onTimedMetadata(_ metadata: OGTimedMetadata) {
        let color: Color
        switch metadata.type {
        case .id3: color = Color(red: 0x82 / 255, green: 0xB1 / 255, blue: 0xFF / 255)
        case .emsg: color = Color(red: 0xCE / 255, green: 0x93 / 255, blue: 0xD8 / 255)
        case .dateRange: color = Ink.accent
        }
        addRow(atMs: metadata.startMs, kind: metadata.type.description, kindColor: color,
               durationMs: metadata.durationMs, details: describe(metadata))
        if isAdBreak(metadata) { announceBreak(metadata) }
    }

    func onProgress(positionMs: Int64, bufferedMs: Int64, durationMs: Int64) {
        move(to: positionMs, crossing: !seeking)
    }

    func onSeekStarted(fromMs: Int64, toMs: Int64) {
        seeking = true
        pass += 1
        move(to: toMs, crossing: false)
    }

    /// `onProgress` ticks only while playing — where a seek lands also moves
    /// the playhead, so a paused seek out of the break hides the chip too.
    func onSeekCompleted(positionMs: Int64) {
        seeking = false
        move(to: positionMs, crossing: false)
    }

    // MARK: Simulated tracker

    private func isAdBreak(_ cue: OGTimedMetadata) -> Bool {
        cue.fields["CLASS"] == adBreakClass
            || cue.fields["SCTE35-OUT"] != nil
            || (cue.schemeIdUri?.hasPrefix("urn:scte:scte35") ?? false)
    }

    private func announceBreak(_ cue: OGTimedMetadata) {
        guard let duration = cue.durationMs else { return } // no length, nothing to count down
        let start = cue.startMs
        let end = start + duration
        let known = breaks.first { start < $0.endMs && $0.startMs < end }
        let label = cue.type == .dateRange ? (cue.id ?? "ad break") : "SCTE-35 event \(cue.id ?? "?")"
        let brk = known ?? AdBreak(startMs: start, endMs: end, label: label)
        if known == nil { breaks.append(brk) }
        // Another carrier of a break already announced in this pass.
        if known != nil, brk.pass == pass { return }
        brk.pass = pass
        brk.fired.removeAll()
        // Crossing the start: the start beacon is due. Landing mid-break
        // (a seek, or playback starting inside it): only what is still ahead.
        brk.cursorMs = abs(positionMs - start) <= 1_000 ? start - 1 : positionMs
        fireCrossed(brk, at: positionMs)
    }

    private func move(to pos: Int64, crossing: Bool) {
        positionMs = pos
        for brk in breaks {
            if crossing { fireCrossed(brk, at: pos) }
            brk.cursorMs = pos
        }
    }

    private func fireCrossed(_ brk: AdBreak, at pos: Int64) {
        for beacon in Beacon.allCases {
            let at = brk.startMs + Int64(Double(brk.endMs - brk.startMs) * beacon.fraction)
            guard !brk.fired.contains(beacon), brk.cursorMs < at, at <= pos else { continue }
            brk.fired.insert(beacon)
            addRow(atMs: at, kind: "BEACON",
                   kindColor: Color(red: 0x9C / 255, green: 0xCC / 255, blue: 0x65 / 255),
                   durationMs: nil, details: "\(beacon.label) — \(brk.label) (simulated tracker)")
            eventLog.add("beacon: \(beacon.label) (\(brk.label), simulated)")
        }
    }

    private func addRow(atMs: Int64, kind: String, kindColor: Color, durationMs: Int64?, details: String) {
        rows.insert(Row(id: nextRowId, atMs: atMs, kind: kind, kindColor: kindColor,
                        durationMs: durationMs, details: details), at: 0)
        nextRowId += 1
    }
}

/// The attributes worth reading first; the rest follow alphabetically.
private let leadingFields = ["ID", "CLASS", "X-TITLE", "TIT2"]
/// Shown elsewhere in the row (position, duration).
private let rowFields: Set<String> = ["START-DATE", "DURATION", "PLANNED-DURATION"]

private func describe(_ cue: OGTimedMetadata) -> String {
    if cue.type == .emsg {
        return [cue.schemeIdUri.map { "scheme \($0)" },
                cue.value.map { "value \u{201C}\($0)\u{201D}" },
                cue.id.map { "id \u{201C}\($0)\u{201D}" },
                cue.messageData.map { "\($0.count) bytes" }]
            .compactMap { $0 }
            .joined(separator: "  ·  ")
    }
    let rank = { (key: String) in leadingFields.firstIndex(of: key) ?? Int.max }
    return cue.fields.keys
        .filter { !rowFields.contains($0) }
        .sorted { rank($0) != rank($1) ? rank($0) < rank($1) : $0 < $1 }
        .map { key in
            let value = cue.fields[key] ?? ""
            if value.hasPrefix("0x"), value.count > 20 {
                return "\(key) \(value.prefix(10))…\(value.suffix(4))"
            }
            return "\(key) \u{201C}\(value)\u{201D}"
        }
        .joined(separator: "  ·  ")
}

/// 41.2 s → "0:41.2".
private func formatPosition(_ ms: Int64) -> String {
    let tenths = (max(0, ms) + 50) / 100
    return String(format: "%lld:%02lld.%lld", tenths / 600, (tenths / 10) % 60, tenths % 10)
}
