import Foundation

public enum TrackTimingConstants {
    /// This determines the resolution of the resulting beat map.
    /// ~12 ms (86 Hz) is a fair compromise between accuracy and analysis speed,
    /// matching the preferred window/step sizes from BeatTrack VAMP.
    /// Derived from the Queen Mary beat-analysis default step of `0.01161s`.
    public static let defaultStepSeconds = 0.01161
}
