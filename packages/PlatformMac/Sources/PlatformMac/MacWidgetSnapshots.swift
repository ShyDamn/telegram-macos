import AppKit
import PlatformServices

final class MacWidgetSnapshots: PlatformWidgetSnapshots {
    func capture(host: PlatformHost) -> PlatformWidgetSnapshot? {
        guard let view = host as? NSView, let window = view.window, let rootLayer = view.layer else { return nil }
        return capture(layer: rootLayer, backingScale: window.backingScaleFactor)
    }

    static func observeBounds(of view: NSView, _ changed: @escaping () -> Void) -> PlatformObservation {
        view.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        let token = center.addObserver(forName: NSView.boundsDidChangeNotification, object: view, queue: nil) { _ in changed() }
        return PlatformBlockObservation { center.removeObserver(token) }
    }

    func capture(layer: CALayer, backingScale: CGFloat) -> PlatformWidgetSnapshot? {
        CATransaction.lock()
        defer { CATransaction.unlock() }
        let layers = (layer.sublayers ?? []).flatMap { $0.delegate == nil ? ($0.sublayers ?? []) : [$0] }
            .filter { $0.delegate != nil && !($0.delegate is NSView) }
        guard !layers.isEmpty else { return nil }

        var tiles: [MacWidgetSnapshot.Tile] = []
        tiles.reserveCapacity(layers.count)
        var bytes = 0
        for layer in layers {
            guard let contents = layer.contents,
                  let width = Int(exactly: (layer.bounds.width * backingScale).rounded(.towardZero)),
                  let height = Int(exactly: (layer.bounds.height * backingScale).rounded(.towardZero)),
                  width >= 0, height >= 0 else { return nil }
            let pixels = width.multipliedReportingOverflow(by: height)
            let tileBytes = pixels.partialValue.multipliedReportingOverflow(by: 4)
            let total = bytes.addingReportingOverflow(tileBytes.partialValue)
            guard !pixels.overflow, !tileBytes.overflow, !total.overflow else { return nil }
            bytes = total.partialValue
            tiles.append(.init(frame: layer.frame, contents: contents, scale: layer.contentsScale))
        }
        return MacWidgetSnapshot(tiles: tiles, byteCount: bytes)
    }

    func capture(nativeImage: AnyObject) -> PlatformWidgetSnapshot? {
        guard let image = nativeImage as? NSImage, image.size.width > 0, image.size.height > 0,
              let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let bytes = bitmap.bytesPerRow.multipliedReportingOverflow(by: bitmap.height)
        guard !bytes.overflow else { return nil }
        let tile = MacWidgetSnapshot.Tile(frame: CGRect(origin: .zero, size: image.size), contents: bitmap,
                                           scale: CGFloat(bitmap.width) / image.size.width)
        return MacWidgetSnapshot(tiles: [tile], byteCount: bytes.partialValue)
    }

    func install(_ snapshot: PlatformWidgetSnapshot, in destination: AnyObject) {
        guard let snapshot = snapshot as? MacWidgetSnapshot, let host = destination as? CALayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        host.sublayers?.forEach { $0.removeFromSuperlayer() }
        for tile in snapshot.tiles {
            let layer = CALayer()
            layer.anchorPoint = .zero
            layer.contentsGravity = .topLeft
            layer.frame = tile.frame
            layer.contentsScale = tile.scale
            layer.contents = tile.contents
            host.addSublayer(layer)
        }
    }
}

private final class MacWidgetSnapshot: PlatformWidgetSnapshot {
    struct Tile {
        let frame: CGRect
        let contents: Any
        let scale: CGFloat
    }

    let tiles: [Tile]
    let byteCount: Int

    init(tiles: [Tile], byteCount: Int) {
        self.tiles = tiles
        self.byteCount = byteCount
    }
}
