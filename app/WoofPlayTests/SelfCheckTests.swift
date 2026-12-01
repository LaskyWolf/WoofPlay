import XCTest
@testable import WoofPlay

final class SelfCheckTests: XCTestCase {
    /// A check that fails stops the app here, and the log shows its file and line.
    func testSelfChecks() async {
        await SelfChecks.run()
    }
}
