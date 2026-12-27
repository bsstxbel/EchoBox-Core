import AppKit
import Testing
@testable import RemoteMic

@Suite("Mission Control navigation")
struct MissionControlNavigatorTests {
    @Test func staggeredWindowsAndEdges() {
        let frames = [
            CGRect(x: 19, y: 110, width: 630, height: 378),
            CGRect(x: 788, y: 112, width: 438, height: 223),
            CGRect(x: 872, y: 351, width: 579, height: 357),
            CGRect(x: 337, y: 500, width: 522, height: 362)
        ]
        for (start, key, end) in [(0, RemoteButton.right, 1), (1, .down, 2),
                                  (2, .left, 3), (3, .up, 0), (0, .left, 0), (1, .up, 1)] {
            #expect(MissionControlNavigator.neighbor(in: frames, from: start, direction: key) == end)
        }
    }

    @Test @MainActor func earlyKeysAndConfirmation() {
        var pressed = [Int]()
        var location = CGPoint(x: -50, y: 20)
        let navigator = MissionControlNavigator(windows: {
            [-100, 0].map { x in
                .init(frame: CGRect(x: x, y: 0, width: 100, height: 100)) {
                    pressed.append(x)
                    return true
                }
            }
        }, pointer: { location }, hover: { location = $0; return true })
        #expect(!navigator.handle(.ok))
        navigator.triggered()
        #expect(!navigator.handle(.back))
        #expect(navigator.handle(.right))
        navigator.refresh()
        #expect(location == CGPoint(x: 50, y: 50))
        #expect(navigator.handle(.ok))
        #expect(pressed == [0])
        #expect(!navigator.handle(.left))
    }

    @Test @MainActor func closedAndRetried() {
        var visible = true
        let navigator = MissionControlNavigator(windows: {
            visible ? [.init(frame: CGRect(x: 0, y: 0, width: 80, height: 60), press: { false })] : []
        }, pointer: { .zero }, hover: { _ in true })
        navigator.triggered()
        navigator.refresh()
        #expect(navigator.handle(.ok))
        #expect(navigator.active)
        visible = false
        #expect(!navigator.handle(.down))
        navigator.triggered()
        navigator.triggered()
        #expect(!navigator.active)
    }

    @Test @MainActor func openingTimeoutDropsQueuedConfirmation() {
        var presses = 0
        var opened = false
        let navigator = MissionControlNavigator(windows: {
            opened ? [.init(frame: CGRect(x: 0, y: 0, width: 40, height: 40), press: {
                presses += 1
                return true
            })] : []
        }, pointer: { .zero }, hover: { _ in true })
        navigator.triggered()
        #expect(navigator.handle(.ok))
        navigator.refresh(now: .infinity)
        #expect(!navigator.active)
        opened = true
        navigator.triggered()
        navigator.refresh()
        #expect(presses == 0)
        #expect(navigator.handle(.ok))
        #expect(presses == 1)
    }
}
