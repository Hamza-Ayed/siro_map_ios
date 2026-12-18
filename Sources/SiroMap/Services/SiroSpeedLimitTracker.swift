import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(UIKit)
import UIKit
#endif

public struct SiroSpeedLimitStatus {
    public let currentSpeedKmh: Double
    public let speedLimitKmh: Int?
    public let isOverspeeding: Bool
    public let shouldAlert: Bool
}

/// Tracks posted road speed limits along a `SiroCommercialRoute`, applies +2 km/h GPS
/// calibration when moving to match dashboard speedometers, and plays a subtle two-tone
/// chime with double haptic impact when overspeeding.
public final class SiroSpeedLimitTracker {
    public let speedCalibrationOffsetKmh: Double
    public let overspeedToleranceKmh: Double
    public let hysteresisKmh: Double
    public let alertCooldownSeconds: TimeInterval

    private var lastLimitKmh: Int?
    private var isOverspeeding = false
    private var lastAlertAt: Date?
    #if canImport(AVFoundation)
    private var chimePlayer: AVAudioPlayer?
    #endif

    public init(
        speedCalibrationOffsetKmh: Double = 2.0,
        overspeedToleranceKmh: Double = 5.0,
        hysteresisKmh: Double = 2.0,
        alertCooldownSeconds: TimeInterval = 35.0
    ) {
        self.speedCalibrationOffsetKmh = speedCalibrationOffsetKmh
        self.overspeedToleranceKmh = overspeedToleranceKmh
        self.hysteresisKmh = hysteresisKmh
        self.alertCooldownSeconds = alertCooldownSeconds
    }

    public func reset() {
        lastLimitKmh = nil
        isOverspeeding = false
        lastAlertAt = nil
    }

    /// Adds +2 km/h when moving (>= 2 km/h) so GPS aligns with the vehicle's dashboard speedometer.
    public static func calibrateSpeedKmh(_ rawSpeedKmh: Double, offsetKmh: Double = 2.0) -> Double {
        guard rawSpeedKmh.isFinite, rawSpeedKmh >= 2.0 else { return 0.0 }
        return min(max(rawSpeedKmh + offsetKmh, 0.0), 320.0)
    }

    public func evaluate(
        route: SiroCommercialRoute?,
        segmentIndex: Int,
        rawSpeedKmh: Double,
        now: Date = Date()
    ) -> SiroSpeedLimitStatus {
        let calibrated = Self.calibrateSpeedKmh(rawSpeedKmh, offsetKmh: speedCalibrationOffsetKmh)
        guard let limit = route?.speedLimit(at: segmentIndex), limit > 0 else {
            lastLimitKmh = nil
            isOverspeeding = false
            return SiroSpeedLimitStatus(
                currentSpeedKmh: calibrated,
                speedLimitKmh: nil,
                isOverspeeding: false,
                shouldAlert: false
            )
        }

        if let prev = lastLimitKmh, limit < prev {
            isOverspeeding = false
            lastAlertAt = nil
        }
        lastLimitKmh = limit

        let triggerSpeed = Double(limit) + overspeedToleranceKmh
        let clearSpeed = Double(limit) + max(0.0, overspeedToleranceKmh - hysteresisKmh)
        var shouldAlert = false

        if calibrated > triggerSpeed {
            let cooldownElapsed = lastAlertAt.map { now.timeIntervalSince($0) >= alertCooldownSeconds } ?? true
            if !isOverspeeding || cooldownElapsed {
                shouldAlert = true
                lastAlertAt = now
            }
            isOverspeeding = true
        } else if calibrated <= clearSpeed {
            isOverspeeding = false
        }

        return SiroSpeedLimitStatus(
            currentSpeedKmh: calibrated,
            speedLimitKmh: limit,
            isOverspeeding: isOverspeeding,
            shouldAlert: shouldAlert
        )
    }

    /// Plays the bundled subtle two-tone chime and triggers a gentle double haptic tap.
    public func triggerOverspeedFeedback(muted: Bool = false) {
        #if canImport(AVFoundation)
        if !muted, let url = Bundle.module.url(forResource: "speed_chime", withExtension: "mp3", subdirectory: "audio") {
            do {
                let player = try AVAudioPlayer(contentsOf: url)
                player.volume = 0.75
                player.prepareToPlay()
                player.play()
                self.chimePlayer = player
            } catch {}
        }
        #endif
        #if canImport(UIKit) && !os(watchOS)
        DispatchQueue.main.async {
            let heavy = UIImpactFeedbackGenerator(style: .heavy)
            heavy.prepare()
            heavy.impactOccurred()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                let med = UIImpactFeedbackGenerator(style: .medium)
                med.impactOccurred()
            }
        }
        #endif
    }
}
