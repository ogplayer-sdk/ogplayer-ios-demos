import Foundation
import OGPlayerCore

/// The parts of Tears of Steel. In your app these times come from your backend.
private let tearsOfSteelMarkers: [OGMarker] = [
    .intro(startMs: 0, endMs: 25_000),
    .credits(startMs: 590_000, endMs: 705_000),
    .chapter(startMs: 0, title: "Opening"),
    .chapter(startMs: 25_000, title: "The Bridge"),
    .chapter(startMs: 50_000, title: "Control Room"),
    .chapter(startMs: 130_000, title: "The Rooftop"),
    .chapter(startMs: 230_000, title: "The Plan"),
    .chapter(startMs: 330_000, title: "Second Chance"),
    .chapter(startMs: 440_000, title: "The Attack"),
    .chapter(startMs: 510_000, title: "Face to Face"),
    .chapter(startMs: 590_000, title: "Credits"),
    .chapter(startMs: 705_000, title: "Epilogue"),
]

/// Two episodes, both Tears of Steel: the first one ends with the "Up next" card.
let skipIntroEpisodes = ["Episode 1", "Episode 2"].compactMap { title in
    OGMediaItem(
        urlString: "https://media.ogplayer.tv/tos/master.m3u8",
        title: title,
        thumbnailTrack: URL(string: "https://media.ogplayer.tv/tos/storyboard/storyboard.vtt"),
        markers: tearsOfSteelMarkers
    )
}
