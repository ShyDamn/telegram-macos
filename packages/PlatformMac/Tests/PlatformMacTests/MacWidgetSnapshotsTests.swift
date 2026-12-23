import AppKit
import XCTest
@testable import PlatformMac

final class MacWidgetSnapshotsTests: XCTestCase {
    private final class TileDelegate: NSObject, CALayerDelegate {}

    private func bitmap() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    func testSnapshotCaptureAndInstallPreserveTileFramesScaleAndBytes() throws {
        let service = MacWidgetSnapshots()
        let root = CALayer()
        XCTAssertNil(service.capture(layer: root, backingScale: 2))
        let group = CALayer()
        let tile = CALayer()
        let delegate = TileDelegate()
        let image = try bitmap()
        let frame = CGRect(x: 12, y: 8, width: 4, height: 3)
        tile.frame = frame
        tile.delegate = delegate
        tile.contents = image
        tile.contentsScale = 2
        group.addSublayer(tile)
        root.addSublayer(group)
        let snapshot = try withExtendedLifetime(delegate) {
            try XCTUnwrap(service.capture(layer: root, backingScale: 2))
        }
        XCTAssertEqual(snapshot.byteCount, 8 * 6 * 4)
        let destination = CALayer()
        destination.addSublayer(CALayer())
        service.install(snapshot, in: destination)
        XCTAssertEqual(destination.sublayers?.count, 1)
        let installed = try XCTUnwrap(destination.sublayers?.first)
        XCTAssertEqual(installed.frame, frame)
        XCTAssertEqual(installed.contentsScale, 2)
        let contents = try XCTUnwrap(installed.contents) as AnyObject
        XCTAssertTrue(contents === image)
        tile.contents = nil
        withExtendedLifetime(delegate) { XCTAssertNil(service.capture(layer: root, backingScale: 2)) }
    }

    func testImageSnapshotPreservesIntrinsicScale() throws {
        let service = MacWidgetSnapshots()
        let image = try bitmap()
        let native = NSImage(cgImage: image, size: NSSize(width: 4, height: 3))
        let snapshot = try XCTUnwrap(service.capture(nativeImage: native))
        let layer = CALayer()
        service.install(snapshot, in: layer)
        let installed = try XCTUnwrap(layer.sublayers?.first)
        XCTAssertEqual(snapshot.byteCount, image.bytesPerRow * image.height)
        XCTAssertEqual(installed.frame, CGRect(x: 0, y: 0, width: 4, height: 3))
        XCTAssertEqual(installed.contentsScale, 2)
    }

    func testObserveBoundsChangesMatchesNativeNotifications() {
        let clip = NSClipView()
        let center = NotificationCenter.default
        var notifications = 0
        let observation = MacWidgetSnapshots.observeBounds(of: clip) { notifications += 1 }
        XCTAssertTrue(clip.postsBoundsChangedNotifications)
        center.post(name: NSView.boundsDidChangeNotification, object: NSView())
        center.post(name: NSView.frameDidChangeNotification, object: clip)
        XCTAssertEqual(notifications, 0)
        center.post(name: NSView.boundsDidChangeNotification, object: clip)
        XCTAssertEqual(notifications, 1)
        observation.cancel()
        center.post(name: NSView.boundsDidChangeNotification, object: clip)
        XCTAssertEqual(notifications, 1)
    }
}
