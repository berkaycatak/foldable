import Flutter
import UIKit
import XCTest


@testable import foldable

// This demonstrates a simple unit test of the Swift portion of this plugin's implementation.
//
// See https://developer.apple.com/documentation/xctest for more information about using XCTest.

class RunnerTests: XCTestCase {

  func testGetPlatformVersion() {
    let plugin = FoldablePlugin()

    let call = FlutterMethodCall(methodName: "getPlatformVersion", arguments: [])

    let resultExpectation = expectation(description: "result block must be called.")
    plugin.handle(call) { result in
      XCTAssertEqual(result as! String, "iOS " + UIDevice.current.systemVersion)
      resultExpectation.fulfill()
    }
    waitForExpectations(timeout: 1)
  }

}

/// Stands in for `UIHingeInteractionUpdate`, read through key-value coding.
private final class FakeUpdate: NSObject {
  @objc let hinge: NSObject?
  init(hinge: NSObject?) { self.hinge = hinge }
}

/// Stands in for `UIHinge`: status 3 is fully open, angle is in radians.
private final class FakeHinge: NSObject {
  @objc let status = NSNumber(value: 3)
  @objc let angle = NSNumber(value: Double.pi)
}

private final class FakeHingeSource: HingeSource {
  static var isAvailable: Bool { return true }
  var hasHinge: Bool?
  var currentReading: HingeReading?
  var strategy: String { return "fake" }
  func start(on view: UIView, onChange: @escaping (HingeReading) -> Void) -> Bool { true }
  func stop() {}
}

class HingeNilTests: XCTestCase {

  func testNilAfterHingeKeepsTheHinge() {
    let source = RuntimeHingeSource()
    source.handle(FakeUpdate(hinge: FakeHinge()))
    source.handle(FakeUpdate(hinge: nil))

    XCTAssertEqual(source.hasHinge, true)
    XCTAssertEqual(source.currentReading?.status, .fullyOpen)
  }

  func testNilFirstStillMeansNoHinge() {
    let source = RuntimeHingeSource()
    source.handle(FakeUpdate(hinge: nil))

    XCTAssertEqual(source.hasHinge, false)
    XCTAssertEqual(source.currentReading?.status, .unknown)
  }

  func testNothingIsSentAfterTheEndOfTheStream() {
    let source = FakeHingeSource()
    let handler = HingeStreamHandler(hingeSource: source, snapshotBuilder: { _ in ["k": 1] })
    var sent: [Any?] = []
    _ = handler.onListen(withArguments: nil, eventSink: { sent.append($0) })

    source.hasHinge = false
    handler.emit(HingeReading.none)
    handler.emit(HingeReading.none)

    XCTAssertEqual(sent.count, 2)
    XCTAssertTrue(sent.last as AnyObject === FlutterEndOfEventStream as AnyObject)
  }
}
