/**
 * وظيفة الملف: يتحقق من فك الخط المرمّز الذي يعيده /api/maps/route (مثال Google المرجعي).
 */
import XCTest
@testable import SiroMap

final class SiroRoutingParseTests: XCTestCase {
    func testDecodePolylineGoogleReference() {
        let pts = SiroRoutingService.decodePolyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        XCTAssertEqual(pts.count, 3)
        XCTAssertEqual(pts[0].latitude, 38.5, accuracy: 1e-6)
        XCTAssertEqual(pts[0].longitude, -120.2, accuracy: 1e-6)
        XCTAssertEqual(pts[2].latitude, 43.252, accuracy: 1e-6)
        XCTAssertEqual(pts[2].longitude, -126.453, accuracy: 1e-6)
    }

    func testJsStringEscapes() {
        XCTAssertEqual(SiroMapView.jsString("a'b\"c</script>"), "\"a'b\\\"c<\\/script>\"")
    }
}
