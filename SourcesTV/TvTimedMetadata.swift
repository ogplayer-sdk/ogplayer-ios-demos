import SwiftUI
import OGPlayerCore

/// Tears of Steel with timed metadata, a 90 s program: ID3 tags in the
/// MPEG-TS segments, the ad break and chapter 3 as EXT-X-DATERANGE tags.
let tvTimedMetadataURL = "https://media.ogplayer.tv/tos-metadata/hls-ts/master.m3u8"

/// The DATERANGE CLASS this stream gives its ad break.
private let adBreakClass = "urn:ogplayer:demo:ad-break"
private let accent = Color(red: 0xF6 / 255, green: 0xC4 / 255, blue: 0x45 / 255)

/// The timed-metadata scenario on a TV, where the player is the whole screen:
/// the "Ad break · 0:10" chip top-left, below the title line (driven only by
/// the ad-break cue and the playhead), and the newest cues in a narrow panel
/// top-right (under a third of the width), clear of the bottom bar. Labels
/// only — nothing here takes focus; the remote stays on the player's chrome.
struct TvTimedMetadataOverlay: View {
    @ObservedObject var cues: TvCueLog

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let chip = cues.adChipText {
                Text(chip)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255))
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(accent, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("tv_ad_chip")
                    .padding(.leading, 96).padding(.top, 160)
            }
            // The newest four, each one whole: when four would reach the scrub
            // bar the panel shows three (then two, then one) — a row is left out
            // with the older ones, never cut.
            ViewThatFits(in: .vertical) {
                cuePanel(newest: 4)
                cuePanel(newest: 3)
                cuePanel(newest: 2)
                cuePanel(newest: 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            // The bottom inset keeps the panel above the scrub bar (~880pt) while the chrome is up.
            .padding(.trailing, 96).padding(.top, 160).padding(.bottom, 240)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func cuePanel(newest count: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("CUES · NEWEST FIRST")
                .font(.system(size: 24, weight: .semibold)).tracking(1.6)
                .foregroundStyle(.white.opacity(0.48))
            if cues.rows.isEmpty {
                Text("Cues appear here as the playhead reaches them.")
                    .font(.system(size: 26)).foregroundStyle(.white.opacity(0.6))
                    .padding(.top, 16)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(cues.rows.prefix(count)) { row in TvCueRowView(row: row) }
        }
        .padding(.horizontal, 32).padding(.vertical, 24)
        .frame(width: 600, alignment: .leading)
        .background(Color(red: 0x10 / 255, green: 0x13 / 255, blue: 0x12 / 255).opacity(0.85),
                    in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.1), lineWidth: 2))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tv_cue_log")
    }
}

private struct TvCueRowView: View {
    let row: TvCueLog.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                Text(formatPosition(row.atMs))
                    .font(.system(size: 26, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                Text(row.kind)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(row.kindColor)
                    .padding(.horizontal, 10).padding(.vertical, 2)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                if let duration = row.durationMs {
                    Text(String(format: "%.1f s", Double(duration) / 1000))
                        .font(.system(size: 24)).foregroundStyle(.white.opacity(0.6))
                }
            }
            // One attribute per line in the narrow panel; a value too long for
            // its line wraps, and an entry stops at four lines with an ellipsis.
            Text(row.details.replacingOccurrences(of: "  ·  ", with: "\n"))
                .font(.system(size: 26))
                .lineSpacing(3)
                .foregroundStyle(.white)
                .lineLimit(4)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The cue list plus a simulated SSAI tracker (the iPhone demo's
/// `TimedMetadataLog`, for the TV target): it watches for ad-break cues — a
/// DATERANGE of CLASS `urn:ogplayer:demo:ad-break`, or any cue carrying
/// SCTE-35 — and fires start / quartile / complete beacons as the playhead
/// crosses them. Overlapping carriers of the same break count as one break.
@MainActor
final class TvCueLog: ObservableObject, PlaybackListener {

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

    /// Beacons go to the screen's event log too (set when the screen attaches the tracker).
    weak var eventLog: EventLogState?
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
        case .dateRange: color = accent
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
            eventLog?.add("beacon: \(beacon.label) (\(brk.label), simulated)")
        }
    }

    private func addRow(atMs: Int64, kind: String, kindColor: Color, durationMs: Int64?, details: String) {
        rows.insert(Row(id: nextRowId, atMs: atMs, kind: kind, kindColor: kindColor,
                        durationMs: durationMs, details: details), at: 0)
        nextRowId += 1
        if rows.count > 60 { rows.removeLast() }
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
