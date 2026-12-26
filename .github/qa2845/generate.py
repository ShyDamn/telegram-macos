import json
import sys
from pathlib import Path


def section(source, start, end):
    pos = source.index(start)
    return source[pos:source.index(end, pos + len(start))].rstrip()


def one(source, old, new):
    if source.count(old) != 1:
        raise ValueError(f"Expected one occurrence of {old!r}")
    return source.replace(old, new)


def generate(app, loom):
    fixtures = (app / "packages/PlatformServices/Tests/PlatformServicesTests/DesktopWindowsTests.swift").read_text(encoding="utf-8")
    portable = (app / "packages/SharedCore/Sources/LoomSignalBridge/Portable/PortableHost.swift").read_text(encoding="utf-8")
    base = (loom / "Sources/LoomNavigation/Portable/HostView.swift").read_text(encoding="utf-8")
    windows = (loom / "Sources/LoomUI/Portable/PortableWindows.swift").read_text(encoding="utf-8")
    presenter = (loom / "Devkit/desktop/Sources/LoomDesktop/PresentedWindows.swift").read_text(encoding="utf-8")
    fields = section(fixtures, "        private static var numbers", "        func show(focused:")
    fields = one(fields, "        var isVisible = false\n        var isKeyWindow = false", "")
    fields = one(fields, "weak var app: Application?", "unowned let app: Application")
    fields = one(fields, "app, frame)\n        }", "app, frame)\n            super.init()\n            subscribe()\n        }")
    observers = section(portable, "        observers = [(Self.didBecomeKeyNotification", " + [watch(LoomHostView.frameDidChangeNotification")
    activation = section(portable, "        observers += [\n            NotificationCenter.default.observe([application.notification(.didResignActive)", "    private func copies()")
    tracking = section(portable, "    private func announce(_ event: PlatformApplicationEvent)", "    private var input: LoomViewInput")
    visible = section(portable, "    open override func shownChanged(", "    fileprivate func startHidden(")
    show = section(windows, "        isVisible = shown\n        shownChanged(shown)", "    open override var isFullScreen")
    parts = {
        "watch": section(portable, "private func watch(", "final class HostInput:"),
        "names": section(base, "    public static let didBecomeKeyNotification", "    public static let didChangeFocusNotification"),
        "setter": section(base, "    public var isKeyWindow = true {", "    public init(size:"),
        "front": section(base, "    open func makeKeyAndOrderFront(", "    open func orderFrontRegardless").replace("open func", "func"),
        "fields": fields,
        "observers": observers,
        "activation": activation,
        "tracking": tracking.replace("Platform.current.application", "app"),
        "visible": one(visible, "open override func", "func"),
        "show": one(show, "open override func", "override func").replace("Self.presenter?", "presenter?"),
        "order": section(windows, "    public func orderFront(_ sender:", "    public func closeOrHide()"),
        "support": section(fixtures, "        var isExposed: Bool", "    private let host = Host()"),
        "becameKey": section(presenter, "    func becameKey(_ window: LoomViewWindow) {", "    func allowsClosing("),
    }
    code = TEMPLATE
    for key, value in parts.items():
        code = one(code, f"@{key}@", value)
    return code


MANIFEST = """// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WindowProbe",
    dependencies: [.package(name: "PlatformServices", path: @path@)],
    targets: [.executableTarget(name: "WindowProbe", dependencies: [
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "PlatformTestSupport", package: "PlatformServices")
    ])]
)
"""

TEMPLATE = r"""
import Foundation
import PlatformServices
import PlatformTestSupport

@watch@

private final class Probe {
    private class BaseWindow: NSObject {
        var isVisible = false
@names@
@setter@
@front@
    }

    private final class Flag {
        private(set) var value = false
        func set(_ value: Bool) { self.value = value }
    }

    private final class Window: BaseWindow, PlatformTrackedWindow {
        private var wasKeyBeforeResign = false
        private var observers: [PlatformObservation] = []
        private let key = Flag(), shown = Flag()
        private let attached: [Window] = []
        private var isBecomingKey = false
        weak var presenter: Presenter?
@fields@
        private func subscribe() {
@observers@
            let application = app
@activation@
@tracking@
@visible@
        private func show(_ shown: Bool) {
@show@
@order@
@support@

    private final class Presenter {
        typealias LoomViewWindow = Window
        let runs = true
        var windows: [Window] = []
        func present(_ window: Window) {
            if !windows.contains(where: { $0 === window }) { windows.append(window) }
        }
        func withdraw(_ window: Window) { windows.removeAll { $0 === window } }
        func activate(_ window: Window) { becameKey(window) }
@becameKey@
    }

    enum Scenario: String, CaseIterable {
        case ordinary, backgroundOpen, presenceFirst, applicationFirst
    }

    private let app = Application(host: Host(), center: .default, eventPrefix: "Probe")
    private let presenter = Presenter()
    private let overlap = CGPoint(x: 250, y: 100)
    private let outsideB = CGPoint(x: 50, y: 100)
    private let scenario: Scenario

    init(_ scenario: Scenario) { self.scenario = scenario }

    private func open(_ name: String, _ frame: CGRect) -> Window {
        let window = Window(name, app, frame)
        window.presenter = presenter
        window.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    private func name(_ window: AnyObject?) -> String { (window as? Window)?.name ?? "-" }

    private func snapshot(_ stage: String) {
        let windows = app.windows.compactMap { $0 as? Window }
        let flags = windows.filter { $0.isKeyWindow }.map { $0.name }.joined()
        let order = windows.map { $0.name }.joined()
        let hit = app.windowHit(at: overlap)?.window
        let outside = app.windowHit(at: outsideB)?.window
        let number = app.windowNumber(at: overlap, below: 0)
        let numbered = app.window(number: number)
        let marked = flags.isEmpty ? "-" : flags
        print("scenario=\(scenario.rawValue) stage=\(stage) active=\(app.isActive) key=\(name(app.keyWindow)) flags=\(marked) order=\(order) overlap=\(name(hit)) numbered=\(name(numbered)) outside=\(name(outside))")
        precondition(name(outside) == "A" && name(hit) == name(numbered))
    }

    private func exercise() {
        app.update(active: true, hidden: false)
        let a = open("A", CGRect(x: 0, y: 0, width: 900, height: 640))
        let frame = CGRect(x: 200, y: 20, width: 500, height: 600)
        let existing = scenario == .backgroundOpen ? nil : open("B", frame)
        if scenario != .ordinary { a.makeKeyAndOrderFront(nil) }
        snapshot("initial")
        precondition(name(app.keyWindow) == (scenario == .ordinary ? "B" : "A"))
        app.update(active: false, hidden: false)
        precondition(app.keyWindow == nil && !a.isKeyWindow && existing?.isKeyWindow != true)
        let b = existing ?? open("B", frame)
        if scenario == .presenceFirst { presenter.becameKey(b) }
        snapshot("background")
        app.update(active: true, hidden: false)
        snapshot("reactivated")
        if scenario == .ordinary {
            precondition(app.keyWindow === b && app.windowHit(at: overlap)?.window === b)
        }
        presenter.becameKey(b)
        snapshot("becameKeyB")
        precondition(app.keyWindow === b && !a.isKeyWindow && b.isKeyWindow)
        if scenario == .applicationFirst { precondition(app.windowHit(at: overlap)?.window === b) }
    }

    func run() {
        app.loop = { [unowned self] in self.exercise() }
        app.run()
        app.loop = {}
    }
}

for scenario in Probe.Scenario.allCases { Probe(scenario).run() }
"""


def main():
    app, loom, output = (Path(arg).resolve() for arg in sys.argv[1:])
    code = generate(app, loom)
    library = json.dumps((app / "packages/PlatformServices").as_posix(), ensure_ascii=False)
    output.mkdir(parents=True, exist_ok=False)
    (output / "Package.swift").write_text(one(MANIFEST, "@path@", library), encoding="utf-8")
    target = output / "Sources/WindowProbe"
    target.mkdir(parents=True)
    (target / "main.swift").write_text(code, encoding="utf-8")


if __name__ == "__main__":
    main()
