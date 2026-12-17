import Foundation

/// Represents an audio track available in the current media.
public struct AudioTrack: Identifiable, Sendable, Equatable {
    public let id: Int
    public let name: String
    /// Raw ISO-639 code as reported by the engine — used for language
    /// preference matching. Never display this directly.
    public let language: String?
    /// Human-readable language for display (e.g. "Inglés"), derived by
    /// `TrackNaming` from server/engine metadata.
    public let languageName: String?
    /// Server `MediaStream.index` backing this row, nil when the row comes
    /// from the engine only (no server metadata matched). A remux/transcode
    /// serves a SINGLE audio: rows with a server index but no engine index
    /// require a server-side switch (re-request with `AudioStreamIndex`).
    public let serverIndex: Int?
    /// Engine option index for direct `AVPlayer` selection, nil when the
    /// served stream doesn't expose this audio (needs server switch).
    public let engineIndex: Int?

    public init(
        id: Int,
        name: String,
        language: String? = nil,
        languageName: String? = nil,
        serverIndex: Int? = nil,
        engineIndex: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.language = language
        self.languageName = languageName
        self.serverIndex = serverIndex
        self.engineIndex = engineIndex
    }

    /// True when selecting this row needs a server-side audio switch
    /// (the current served stream doesn't carry it).
    public var needsServerSwitch: Bool { engineIndex == nil && serverIndex != nil }
}

/// Represents a subtitle track available in the current media.
public struct SubtitleTrack: Identifiable, Sendable, Equatable {
    public let id: Int
    public let name: String
    /// Raw ISO-639 code as reported by the engine — used for language
    /// preference matching. Never display this directly.
    public let language: String?
    /// Human-readable language for display (e.g. "Inglés"), derived by
    /// `TrackNaming` from server/engine metadata.
    public let languageName: String?
    public let isExternal: Bool
    /// Server metadata (overlay tracks only; native options report false).
    /// Used ONLY to order the automatic pick and to label rows
    /// ("Forzados"/"SDH") — never to hide a track.
    public let isForced: Bool
    public let isHearingImpaired: Bool
    public let isDefault: Bool
    /// True when the app renders this track from Jellyfin's SRT endpoint.
    /// This is independent of Jellyfin's `IsExternal` source flag.
    public let usesOverlay: Bool
    /// Jellyfin `MediaStream.Index`; never an AVFoundation option index.
    public let serverIndex: Int?
    /// AVFoundation option index; nil for server-delivered overlay tracks.
    public let engineIndex: Int?

    public init(
        id: Int,
        name: String,
        language: String? = nil,
        languageName: String? = nil,
        isExternal: Bool = false,
        isForced: Bool = false,
        isHearingImpaired: Bool = false,
        isDefault: Bool = false,
        usesOverlay: Bool = false,
        serverIndex: Int? = nil,
        engineIndex: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.language = language
        self.languageName = languageName
        self.isExternal = isExternal
        self.isForced = isForced
        self.isHearingImpaired = isHearingImpaired
        self.isDefault = isDefault
        self.usesOverlay = usesOverlay
        self.serverIndex = serverIndex
        self.engineIndex = engineIndex
    }
}

/// Why a server-declared subtitle track has no playable overlay row (yet).
public enum SubtitleUnavailabilityReason: Sendable, Equatable {
    /// Text track whose SRT download/parse failed — tapping retries.
    case downloadFailed
    /// Image-based track (PGS/VobSub/DVB): the overlay can't render pixels.
    /// Tapping asks the server to burn it in via transcode (hot-swap).
    case bitmapRequiresTranscode
}

/// A server-declared subtitle track that isn't playable in the overlay.
/// Shown in the picker so nothing silently disappears; every row is actionable.
public struct UnavailableSubtitleTrack: Identifiable, Sendable, Equatable {
    /// Server `MediaStream.index` — stable action key (never a positional id).
    public let id: Int
    public let name: String
    public let languageName: String?
    /// Uppercase codec for display (e.g. "PGS", "ASS").
    public let codec: String?
    public let reason: SubtitleUnavailabilityReason

    public init(
        id: Int,
        name: String,
        languageName: String? = nil,
        codec: String? = nil,
        reason: SubtitleUnavailabilityReason
    ) {
        self.id = id
        self.name = name
        self.languageName = languageName
        self.codec = codec
        self.reason = reason
    }
}
