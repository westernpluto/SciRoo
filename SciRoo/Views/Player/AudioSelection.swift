import AVFoundation

/// Chooses the audio track a mode plays from a stream's tracks (see `AudioLanguage`): the
/// Japanese for Sub, the English for Dub, whatever the stream marks as its default.
enum AudioSelection {
    /// Selects the mode's track in `item` once `asset`'s tracks are known. Returns the track
    /// chosen (nil when there's one, or none can be told apart) and whether the stream's audio is
    /// only the other mode's.
    static func apply(_ mode: AudioMode, to item: AVPlayerItem,
                      of asset: AVURLAsset) async -> (chosen: AVMediaSelectionOption?, contradicts: Bool) {
        guard let group = try? await asset.loadMediaSelectionGroup(for: .audible) else { return (nil, false) }
        let options = group.options
        let tracks = options.map { option in
            AudioLanguage.Track(language: option.extendedLanguageTag ?? option.locale?.identifier, name: option.displayName)
        }
        guard let index = AudioLanguage.pick(tracks, for: mode) else {
            return (nil, AudioLanguage.contradicts(tracks, mode: mode))
        }
        // only when it isn't already the one playing: switching tracks restarts the audio, and
        // a needless switch can be heard as a pop
        if options.count > 1, item.currentMediaSelection.selectedMediaOption(in: group) != options[index] {
            item.select(options[index], in: group)
        }
        return (options[index], false)
    }

    /// The player's language preference for `mode`, before the stream's tracks are known.
    static func prefer(_ mode: AudioMode, in player: AVPlayer) {
        player.setMediaSelectionCriteria(
            AVPlayerMediaSelectionCriteria(preferredLanguages: AudioLanguage.preferredLanguages(for: mode),
                                           preferredMediaCharacteristics: nil),
            forMediaCharacteristic: .audible)
    }
}
