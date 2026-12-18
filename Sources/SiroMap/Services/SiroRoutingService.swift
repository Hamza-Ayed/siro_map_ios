/**
 * وظيفة الملف: تنفيذ جزء SiroRoutingService ضمن حزمة العميل أو التطبيق.
 */
import Foundation

public struct SiroRouteStep: Codable {
    public let instructionAr: String
    public let distanceMeters: Double
    public let durationSeconds: Double
    public let maneuverSign: Int
    public let inclinePercentage: Double
    /// `tunnel` or `bridge` when this maneuver leads into one (server `env_next`).
    public var envNext: String? = nil
    /// `kobri` when the bridge is called "كوبري" in this country (Egypt, Saudi Arabia).
    public var envVariant: String? = nil
}

public struct SiroSpeedLimitSegment: Codable {
    public let startIndex: Int
    public let endIndex: Int
    public let kmh: Int

    public init(startIndex: Int, endIndex: Int, kmh: Int) {
        self.startIndex = startIndex
        self.endIndex = endIndex
        self.kmh = kmh
    }
}

public struct SiroCommercialRoute: Codable {
    public let coordinates: [SiroLatLng]
    public let steps: [SiroRouteStep]
    public let totalDistanceMeters: Double
    public let totalDurationSeconds: Double
    public let elevationGainMeters: Double
    public let elevationLossMeters: Double
    public let averageInclinePercentage: Double
    public let maxInclinePercentage: Double
    public let speedLimits: [SiroSpeedLimitSegment]

    public init(
        coordinates: [SiroLatLng],
        steps: [SiroRouteStep],
        totalDistanceMeters: Double,
        totalDurationSeconds: Double,
        elevationGainMeters: Double = 0.0,
        elevationLossMeters: Double = 0.0,
        averageInclinePercentage: Double = 0.0,
        maxInclinePercentage: Double = 0.0,
        speedLimits: [SiroSpeedLimitSegment] = []
    ) {
        self.coordinates = coordinates
        self.steps = steps
        self.totalDistanceMeters = totalDistanceMeters
        self.totalDurationSeconds = totalDurationSeconds
        self.elevationGainMeters = elevationGainMeters
        self.elevationLossMeters = elevationLossMeters
        self.averageInclinePercentage = averageInclinePercentage
        self.maxInclinePercentage = maxInclinePercentage
        self.speedLimits = speedLimits
    }

    /// Posted road speed limit (km/h) at polyline point `index`, or `nil` when unavailable.
    public func speedLimit(at index: Int) -> Int? {
        for seg in speedLimits {
            if index >= seg.startIndex && index <= seg.endIndex && seg.kmh > 0 {
                return seg.kmh
            }
        }
        return nil
    }
}

/**
 * Commercial Routing Service calling Siro SaaS Routing API on iOS (Swift).
 */
public class SiroRoutingService {

    public static let shared = SiroRoutingService()

    private init() {}

    private static let deviceIdDefaultsKey = "com.siro.maps.device_fingerprint_id"

    /// Stable per-installation device fingerprint sent as `x-siro-device-id` for tenant + device metering.
    public static var deviceId: String {
        if let existing = UserDefaults.standard.string(forKey: deviceIdDefaultsKey), existing.count >= 8 {
            return existing
        }
        let fresh = "siro_ios_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())"
        UserDefaults.standard.set(fresh, forKey: deviceIdDefaultsKey)
        return fresh
    }

    public func calculateRoute(
        origin: SiroLatLng,
        destination: SiroLatLng,
        profile: String = "car",
        locale: String = "ar",
        enableSpeedLimits: Bool = false,
        completion: @escaping (Result<SiroCommercialRoute, Error>) -> Void
    ) {
        let slParam = enableSpeedLimits ? "&speedLimits=true" : ""
        let urlStr = "\(SiroMaps.shared.baseUrl)/api/maps/route?" +
            "fromLat=\(origin.latitude)&fromLng=\(origin.longitude)&" +
            "toLat=\(destination.latitude)&toLng=\(destination.longitude)&" +
            "profile=\(profile)&steps=true&locale=\(locale)\(slParam)"

        guard let url = URL(string: urlStr) else {
            completion(.failure(NSError(domain: "SiroMaps", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid URL"])))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(SiroMaps.shared.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.deviceId, forHTTPHeaderField: "x-siro-device-id")
        request.setValue("siro_ios", forHTTPHeaderField: "x-siro-sdk")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }

            guard let data = data else {
                completion(.failure(NSError(domain: "SiroMaps", code: -2, userInfo: [NSLocalizedDescriptionKey: "No data received"])))
                return
            }

            do {
                // رد /api/maps/route مسطّح (distance م، duration ث، points خط مرمّز 1e5)؛ paths[0] القديم مقبول للتوافق.
                // قبل 2026-12-04 كان يُقرأ paths فقط فيفشل كل طلب بـ "Malformed route response".
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let firstPath = ((json["paths"] as? [[String: Any]])?.first) ?? (json["points"] != nil ? json : nil) {

                    let distance = (firstPath["distance"] as? NSNumber)?.doubleValue ?? 0.0
                    let durationSeconds = (firstPath["duration"] as? NSNumber)?.doubleValue
                        ?? ((firstPath["time"] as? NSNumber)?.doubleValue ?? 0.0) / 1000.0

                    var coords: [SiroLatLng] = []
                    if let points = firstPath["points"] as? [String: Any],
                       let list = points["coordinates"] as? [[Double]] {
                        coords = list.map { SiroLatLng(latitude: $0[1], longitude: $0[0]) }
                    } else if let encoded = firstPath["points"] as? String {
                        coords = SiroRoutingService.decodePolyline(encoded)
                    }

                    var steps: [SiroRouteStep] = []
                    if let instructions = firstPath["instructions"] as? [[String: Any]] {
                        steps = instructions.map {
                            SiroRouteStep(
                                instructionAr: $0["text"] as? String ?? "",
                                distanceMeters: ($0["distance"] as? NSNumber)?.doubleValue ?? 0.0,
                                durationSeconds: (($0["time"] as? NSNumber)?.doubleValue ?? 0.0) / 1000.0,
                                maneuverSign: $0["sign"] as? Int ?? 0,
                                inclinePercentage: 0.0,
                                envNext: $0["env_next"] as? String,
                                envVariant: $0["env_variant"] as? String
                            )
                        }
                    }

                    var speedLimits: [SiroSpeedLimitSegment] = []
                    if let rawLimits = firstPath["speedLimits"] as? [[String: Any]] {
                        speedLimits = rawLimits.compactMap { seg in
                            guard let kmh = (seg["kmh"] as? NSNumber)?.intValue, kmh > 0 else { return nil }
                            return SiroSpeedLimitSegment(
                                startIndex: (seg["startIndex"] as? NSNumber)?.intValue ?? 0,
                                endIndex: (seg["endIndex"] as? NSNumber)?.intValue ?? 0,
                                kmh: kmh
                            )
                        }
                    }

                    let route = SiroCommercialRoute(
                        coordinates: coords,
                        steps: steps,
                        totalDistanceMeters: distance,
                        totalDurationSeconds: durationSeconds,
                        elevationGainMeters: ((firstPath["elevationSummary"] as? [String: Any])?["totalAscentMeters"] as? NSNumber)?.doubleValue ?? 0.0,
                        elevationLossMeters: ((firstPath["elevationSummary"] as? [String: Any])?["totalDescentMeters"] as? NSNumber)?.doubleValue ?? 0.0,
                        averageInclinePercentage: 0.0,
                        maxInclinePercentage: 0.0,
                        speedLimits: speedLimits
                    )

                    completion(.success(route))
                } else {
                    completion(.failure(NSError(domain: "SiroMaps", code: -3, userInfo: [NSLocalizedDescriptionKey: "Malformed route response"])))
                }
            } catch {
                completion(.failure(error))
            }
        }.resume()
    }

    /// فك خط Google المرمّز (precision 1e5) إلى نقاط.
    public static func decodePolyline(_ encoded: String) -> [SiroLatLng] {
        let bytes = Array(encoded.utf8)
        var out: [SiroLatLng] = []
        var index = 0, lat = 0, lng = 0
        func next() -> Int {
            var result = 0, shift = 0, b = 0
            repeat {
                guard index < bytes.count else { break }
                b = Int(bytes[index]) - 63; index += 1
                result |= (b & 0x1f) << shift; shift += 5
            } while b >= 0x20
            return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
        }
        while index < bytes.count {
            lat += next(); lng += next()
            out.append(SiroLatLng(latitude: Double(lat) / 1e5, longitude: Double(lng) / 1e5))
        }
        return out
    }
}
