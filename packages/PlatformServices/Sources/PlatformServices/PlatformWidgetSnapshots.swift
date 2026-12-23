public protocol PlatformWidgetSnapshot: AnyObject {
    var byteCount: Int { get }
}

public protocol PlatformWidgetSnapshots: AnyObject {
    func capture(host: PlatformHost) -> PlatformWidgetSnapshot?
    func capture(nativeImage: AnyObject) -> PlatformWidgetSnapshot?
    func install(_ snapshot: PlatformWidgetSnapshot, in destination: AnyObject)
}

final class UnavailableWidgetSnapshots: PlatformWidgetSnapshots {
    static let shared = UnavailableWidgetSnapshots()

    func capture(host: PlatformHost) -> PlatformWidgetSnapshot? { nil }
    func capture(nativeImage: AnyObject) -> PlatformWidgetSnapshot? { nil }
    func install(_ snapshot: PlatformWidgetSnapshot, in destination: AnyObject) {}
}
