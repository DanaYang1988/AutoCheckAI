import Testing
@testable import AutoCheckCore

struct SmokeTests {
    @Test func packageVersionIsDefined() {
        #expect(AutoCheckCoreInfo.version == "0.1.0")
    }
}
