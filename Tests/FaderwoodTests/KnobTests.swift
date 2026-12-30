import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodCore

@MainActor final class KnobTests: XCTestCase {
    private struct Bench: View {
        @State var value = 0.9
        let param: Param, heard: (Double) -> Void
        var body: some View { ParamKnob(param: param, value: param.value(value), target: .effect(UUID(), 0)) { value = $0; heard($0) }.frame(width: 82, height: 90) }
    }
    /// A value that changes width moves its knob a little. That must not count as a drag, or the two chase each other for ever.
    func testDraggingPastAShorterValueEnds() {
        let d = Desk(demo: false); defer { d.close() }
        let stuck = DispatchWorkItem { fatalError("The knob never stopped moving") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: stuck); defer { stuck.cancel() }
        for kind in [EffectKind.limiter, .maximizer, .compressor] { for param in kind.params {
            var heard: [Double] = []
            let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 82, height: 90), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; defer { w.close() }
            let v = NSHostingView(rootView: Bench(param: param) { heard.append($0) }.environmentObject(d.studio)); w.contentView = v; w.orderFront(nil); d.settle(0.05)
            func mouse(_ t: NSEvent.EventType, _ up: Double) -> NSEvent { NSEvent.mouseEvent(with: t, location: NSPoint(x: 41, y: 45 + up), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
            let hit = v.hitTest(NSPoint(x: 41, y: 45))!
            hit.mouseDown(with: mouse(.leftMouseDown, 0))
            for up in stride(from: 1.0, through: 24, by: 1) { hit.mouseDragged(with: mouse(.leftMouseDragged, up)); d.settle(0.002) }
            hit.mouseUp(with: mouse(.leftMouseUp, 24))
            XCTAssertEqual(heard.last ?? 0, 1, accuracy: 0.001, param.name); XCTAssertLessThanOrEqual(heard.count, 26, param.name)
            XCTAssertEqual(heard, heard.sorted(), param.name)      // a steady drag never goes back
        } }
    }
}
