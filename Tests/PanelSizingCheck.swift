import AppKit

@main
struct PanelSizingCheck {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else {
            fputs("Cannot run panel sizing check: no macOS desktop screen is available.\n", stderr)
            exit(2)
        }
        let defaults = UserDefaults.standard
        let keys = ["collapsed", "bellOn", "anchorRight", "anchorTop", "anchorBottom"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        let store = Store()
        store.bellOn = false
        store.collapsed = false
        let controller = PanelController(store: store)
        defer { controller.panel.orderOut(nil) }
        controller.resetPosition()
        settleLayout()
        let empty = controller.panel.frame

        send("UserPromptSubmit", to: store)
        settleLayout()
        let parent = controller.panel.frame
        expectGreater(parent.height, empty.height)
        expectEqual(parent.maxY, empty.maxY, accuracy: 1)
        expectEqual(parent.maxX, empty.maxX, accuracy: 1)

        send("PreToolUse", to: store, extra: ["tool_name": "Agent", "tool_use_id": "child",
                                            "tool_input": ["description": "write tests"]])
        settleLayout()
        let child = controller.panel.frame
        expectGreater(child.height, parent.height)

        let permission = payload("PermissionRequest", extra: ["tool_name": "Bash",
                                                              "tool_input": ["command": "npm test"]])
        store.permission(permission) { _ in }
        settleLayout()
        assertContentFits(controller)
        store.decide("claude:sizing-test", allow: true)

        store.collapsed = true
        settleLayout()
        let pill = controller.panel.frame
        expectLess(pill.width, child.width)
        expectLess(pill.height, child.height)
        expectEqual(pill.maxX, child.maxX, accuracy: 1)
        expectEqual(pill.maxY, child.maxY, accuracy: 1)
        store.collapsed = false
        settleLayout()
        expectEqual(controller.panel.frame.height, child.height, accuracy: 1)

        // Dropping in the lower half must switch subsequent growth to the bottom anchor.
        controller.panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX,
                                                y: screen.visibleFrame.minY + 40))
        controller.drag(.ended)
        settleLayout()
        let bottom = controller.panel.frame
        store.removeSession("claude:sizing-test")
        settleLayout()
        expectEqual(controller.panel.frame.height, empty.height, accuracy: 1)
        expectEqual(controller.panel.frame.minY, bottom.minY, accuracy: 1)
        send("UserPromptSubmit", to: store)
        settleLayout()
        expectEqual(controller.panel.frame.height, parent.height, accuracy: 1)
        expectEqual(controller.panel.frame.minY, bottom.minY, accuracy: 1)

        // A content change during a drag is applied only after the drop.
        controller.drag(.changed)
        let dragging = controller.panel.frame
        send("PreToolUse", to: store, extra: ["tool_name": "Agent", "tool_use_id": "child"])
        settleLayout()
        expectEqual(controller.panel.frame, dragging)
        controller.drag(.ended)
        settleLayout()
        expectGreater(controller.panel.frame.height, dragging.height)
        assertContentFits(controller)

        print("Panel heights: empty=\(empty.height), parent=\(parent.height), child=\(child.height), pill=\(pill.height)")
        let valid = controller.panel.frame
        for invalid in [CGSize(width: NSView.noIntrinsicMetric, height: 40),
                        CGSize(width: 196, height: 0),
                        CGSize(width: CGFloat.nan, height: 40),
                        CGSize(width: 196, height: CGFloat.infinity)] {
            controller.resize(invalid)
            expectEqual(controller.panel.frame, valid)
        }
        print("PASS: growth, shrink, approval, collapse, anchors, drag deferral, and invalid sizes")
    }

    @MainActor
    private static func settleLayout() {
        // Exercise real SwiftUI/AppKit layout and asynchronous invalidation, not manual refit().
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    }

    @MainActor
    private static func assertContentFits(_ controller: PanelController,
                                   file: StaticString = #file, line: UInt = #line) {
        let ideal = controller.panel.contentView!.intrinsicContentSize
        expectEqual(controller.panel.frame.width, ceil(ideal.width), accuracy: 1, file: file, line: line)
        expectEqual(controller.panel.frame.height, ceil(ideal.height), accuracy: 1, file: file, line: line)
    }

    private static func payload(_ event: String, extra: [String: Any] = [:]) -> Payload {
        var json = extra
        json["hook_event_name"] = event
        json["session_id"] = "sizing-test"
        json["cwd"] = "/tmp/sizing-test"
        return Payload(headers: [:], body: try! JSONSerialization.data(withJSONObject: json))
    }

    private static func send(_ event: String, to store: Store, extra: [String: Any] = [:]) {
        store.handle(payload(event, extra: extra))
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T,
                                      file: StaticString = #file, line: UInt = #line) {
    precondition(actual == expected, "Expected \(expected), got \(actual)", file: file, line: line)
}

private func expectEqual(_ actual: CGFloat, _ expected: CGFloat, accuracy: CGFloat,
                         file: StaticString = #file, line: UInt = #line) {
    precondition(abs(actual - expected) <= accuracy,
                 "Expected \(expected) ± \(accuracy), got \(actual)", file: file, line: line)
}

private func expectGreater(_ actual: CGFloat, _ previous: CGFloat,
                           file: StaticString = #file, line: UInt = #line) {
    precondition(actual > previous, "Expected \(actual) > \(previous)", file: file, line: line)
}

private func expectLess(_ actual: CGFloat, _ previous: CGFloat,
                        file: StaticString = #file, line: UInt = #line) {
    precondition(actual < previous, "Expected \(actual) < \(previous)", file: file, line: line)
}
