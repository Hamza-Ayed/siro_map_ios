#if canImport(SwiftUI)
import SwiftUI

/// BYD-inspired figure-8 dual-circle speedometer HUD for the Siro iOS SDK:
/// - Bottom-left smaller circle (black border): current calibrated speed.
/// - Top-right larger circle (red traffic-sign border): posted road speed limit,
///   smoothly hidden when unavailable.
@available(iOS 15.0, macOS 12.0, *)
public struct SiroSpeedBadgeView: View {
    public let currentSpeedKmh: Double
    public let speedLimitKmh: Int?
    public let isOverspeeding: Bool

    public init(currentSpeedKmh: Double, speedLimitKmh: Int? = nil, isOverspeeding: Bool = false) {
        self.currentSpeedKmh = currentSpeedKmh
        self.speedLimitKmh = speedLimitKmh
        self.isOverspeeding = isOverspeeding
    }

    private var hasLimit: Bool {
        if let l = speedLimitKmh { return l > 0 }
        return false
    }

    private var alert: Bool { hasLimit && isOverspeeding }

    public var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Top-right: Posted Road Speed Limit (Red Traffic Sign)
            if hasLimit, let limit = speedLimitKmh {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .overlay(
                            Circle().stroke(Color(red: 0.863, green: 0.149, blue: 0.149), lineWidth: 5.5)
                        )
                        .shadow(color: (alert ? Color.red : Color.black).opacity(alert ? 0.42 : 0.2), radius: 8, y: 3)
                    Text("\(limit)")
                        .font(.system(size: limit >= 100 ? 19 : 22, weight: .black))
                        .foregroundColor(Color(red: 0.067, green: 0.094, blue: 0.153))
                }
                .frame(width: 60, height: 60)
                .offset(x: 40, y: -38)
                .transition(.scale.combined(with: .opacity))
            }

            // Bottom-left: Current Calibrated Speed (Black Border / Red Alert)
            ZStack {
                Circle()
                    .fill(alert ? Color(red: 0.863, green: 0.149, blue: 0.149) : Color.white)
                    .overlay(
                        Circle().stroke(
                            alert ? Color.white : Color(red: 0.067, green: 0.094, blue: 0.153),
                            lineWidth: 3.2
                        )
                    )
                    .shadow(color: (alert ? Color.red : Color.black).opacity(alert ? 0.48 : 0.24), radius: 8, y: 3)
                VStack(spacing: 1) {
                    Text("\(Int(min(max(currentSpeedKmh, 0), 320).rounded()))")
                        .font(.system(size: 19, weight: .black))
                        .foregroundColor(alert ? .white : Color(red: 0.067, green: 0.094, blue: 0.153))
                    Text("كم/س")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(alert ? Color.white.opacity(0.9) : Color(red: 0.294, green: 0.333, blue: 0.388))
                }
            }
            .frame(width: 56, height: 56)
        }
        .frame(width: hasLimit ? 100 : 58, height: hasLimit ? 98 : 58, alignment: .bottomLeading)
        .animation(.spring(response: 0.24, dampingFraction: 0.8), value: hasLimit)
        .animation(.easeInOut(duration: 0.2), value: alert)
    }
}
#endif
