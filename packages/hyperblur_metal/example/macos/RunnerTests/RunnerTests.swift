import XCTest
import hyperblur_metal

final class RunnerTests: XCTestCase {
  func testPluginLinked() {
    XCTAssertTrue(HyperBlurMetalPlugin.isSubclass(of: NSObject.self))
  }
}
