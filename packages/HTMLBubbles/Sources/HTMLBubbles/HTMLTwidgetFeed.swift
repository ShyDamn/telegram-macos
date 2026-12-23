import Foundation
import PlatformServices
import HostedRows
import SwiftSignalKit
import WidgetSandbox

public protocol HTMLTwidgetRow: AnyObject {
    var htmlTwidgetState: HTMLBubbleState { get }
    var htmlTwidgetAppearance: HTMLBubbleAppearance { get }
    var htmlTwidgetWidth: CGFloat { get }
}

let pauseWhileScrollingKey = "HTMLBubbles.pauseWidgetsWhileScrolling"

public enum HTMLTwidgetViewportSource {
    case changes(Signal<Void, NoError>)
    case control(PlatformHost)
}

public protocol HTMLTwidgetHistory: AnyObject {
    var twidgetViewportSource: HTMLTwidgetViewportSource { get }
    var twidgetViewport: CGRect { get }
    var twidgetWindow: PlatformWindow? { get }
    func twidgetRect(for view: PlatformHost) -> CGRect?
    var twidgetCount: Int { get }
    func twidgetVisibleRows(_ inset: CGFloat) -> NSRange
    func twidgetItem(at index: Int) -> HostedRowItem
    func twidgetRect(of item: HostedRowItem) -> CGRect
}

public enum HTMLTwidgetHistories {
    public static var resolve: ((PlatformHost) -> HTMLTwidgetHistory?)?
    private final class WeakAnchor {
        weak var anchor: AnyObject?
        weak var value: AnyObject?

        init(_ history: HTMLTwidgetHistory, anchor: AnyObject) {
            self.anchor = anchor
            self.value = history
        }

        var history: HTMLTwidgetHistory? { value as? HTMLTwidgetHistory }
    }

    private static var anchored: [ObjectIdentifier: WeakAnchor] = [:]

    public static func anchor(_ history: HTMLTwidgetHistory, at anchor: AnyObject) {
        anchored = anchored.filter { $0.value.anchor != nil && $0.value.history != nil }
        anchored[ObjectIdentifier(anchor)] = WeakAnchor(history, anchor: anchor)
    }

    private static func anchoredHistory(at anchor: AnyObject) -> HTMLTwidgetHistory? {
        let identifier = ObjectIdentifier(anchor)
        guard let entry = anchored[identifier], entry.anchor === anchor else {
            anchored[identifier] = nil
            return nil
        }
        guard let history = entry.history else {
            anchored[identifier] = nil
            return nil
        }
        return history
    }

    static func history(of host: PlatformHost) -> HTMLTwidgetHistory? {
        if let history = anchoredHistory(at: host) {
            return history
        }
        var current = host.parentHost
        while let ancestor = current {
            if let history = ancestor as? HTMLTwidgetHistory ?? anchoredHistory(at: ancestor) {
                return history
            }
            if ancestor.isScrollContainer {
                break
            }
            current = ancestor.parentHost
        }
        return resolve?(host)
    }
}

final class HTMLTwidgetTableSpace: WidgetFeedSpace {
    private weak var table: HTMLTwidgetHistory?
    private let observer: Disposable
    private struct Key: Hashable {
        let table: ObjectIdentifier
        let webKit: Bool
    }
    private static var spaces: [Key: HTMLTwidgetTableSpace] = [:]
    private let feed: WidgetFeed
    private static let webKitFeed: WidgetFeed = {
        let feed = WidgetFeed()
        feed.policy.liveBudget = 8
        feed.policy.keepScreens = 1.5
        feed.policy.prefetchScreens = 0.75
        feed.policy.maxPrefetchScreens = 1.5
        feed.policy.pressureLiveBudget = 4
        feed.policy.pressureKeepScreens = 0.5
        return feed
    }()

    static func feed(for engine: HTMLRenderEngine) -> WidgetFeed {
        return engine == .webKit ? webKitFeed : .shared
    }

    static func space(for table: HTMLTwidgetHistory, engine: HTMLRenderEngine) -> HTMLTwidgetTableSpace {
        let key = Key(table: ObjectIdentifier(table), webKit: engine == .webKit)
        if let space = spaces[key], space.table === table {
            return space
        }
        spaces = spaces.filter { $0.value.table != nil }
        let space = HTMLTwidgetTableSpace(table, engine: engine)
        spaces[key] = space
        space.feed.policy.pauseVelocity = UserDefaults.standard.bool(forKey: pauseWhileScrollingKey) ? 900 : 0
        space.feed.watchMemoryPressure()
        space.feed.attach(space)
        return space
    }

    private init(_ table: HTMLTwidgetHistory, engine: HTMLRenderEngine) {
        self.feed = Self.feed(for: engine)
        self.table = table
        switch table.twidgetViewportSource {
        case let .changes(changes):
            observer = changes.start(next: { [feed] _ in feed.setNeedsUpdate() })
        case let .control(control):
            let observation = control.observeBoundsChanges { [feed] in feed.setNeedsUpdate() }
            observer = ActionDisposable { observation.cancel() }
        }
    }

    deinit { observer.dispose() }

    var feedViewport: CGRect {
        return table?.twidgetViewport ?? .zero
    }

    var feedOnScreen: Bool {
        table?.twidgetWindow?.isExposed == true
    }

    func feedSlots(in rect: CGRect) -> [WidgetFeedSlot] {
        guard let table = table, table.twidgetCount > 0 else {
            return []
        }
        let viewport = table.twidgetViewport
        let inset = max(0, viewport.minY - rect.minY, rect.maxY - viewport.maxY)
        let range = table.twidgetVisibleRows(inset)
        guard range.location != NSNotFound, range.length > 0 else {
            return []
        }
        var slots: [WidgetFeedSlot] = []
        let end = min(table.twidgetCount, range.location + range.length)
        let start = max(0, range.location)
        guard start < end else { return [] }
        for index in start..<end {
            let item = table.twidgetItem(at: index)
            guard let row = item as? HTMLTwidgetRow else { continue }
            let state = row.htmlTwidgetState
            guard Self.feed(for: state.engine) === feed, !state.twidgetShown(outside: table) else { continue }
            if let slot = state.twidgetSlot(appearance: row.htmlTwidgetAppearance, width: row.htmlTwidgetWidth, locate: { [weak item, weak table, weak state] in
                guard let item, let table else {
                    return nil
                }
                if let rect = state?.twidgetAttachedRect(in: table) {
                    return rect
                }
                let rect = table.twidgetRect(of: item)
                return rect.isEmpty ? nil : rect
            }) {
                slot.space = self
                slots.append(slot)
            }
        }
        return slots
    }
}

final class HTMLTwidgetSnapshot {
    private let snapshot: PlatformWidgetSnapshot
    private let snapshots: PlatformWidgetSnapshots

    private init(_ snapshot: PlatformWidgetSnapshot, snapshots: PlatformWidgetSnapshots) {
        self.snapshot = snapshot
        self.snapshots = snapshots
    }

    static func capture(host: PlatformHost) -> (snapshot: AnyObject, bytes: Int)? {
        let snapshots = Platform.current.widgetSnapshots
        guard let snapshot = snapshots.capture(host: host) else {
            return nil
        }
        return (HTMLTwidgetSnapshot(snapshot, snapshots: snapshots), snapshot.byteCount)
    }

    static func capture(nativeImage: AnyObject) -> (snapshot: AnyObject, bytes: Int)? {
        let snapshots = Platform.current.widgetSnapshots
        guard let snapshot = snapshots.capture(nativeImage: nativeImage) else {
            return nil
        }
        return (HTMLTwidgetSnapshot(snapshot, snapshots: snapshots), snapshot.byteCount)
    }

    func install(in host: AnyObject) {
        snapshots.install(snapshot, in: host)
    }
}
