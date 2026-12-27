import AppKit
import Testing
@testable import RemoteMic

struct GlobalNavigationTests {
    private func item(_ id: Int32, _ x: CGFloat, _ y: CGFloat, pane: Int32? = 80) -> NavigationAX.Item {
        .init(node: AXUIElementCreateApplication(id),frame:CGRect(x:x,y:y,width:28,height:28),
              role:"AXButton",region:pane.map { AXUIElementCreateApplication($0) },action:"AXPress")
    }

    @Test func edgeDoesNotSelectWindowCloseOrSidebar() {
        let first = item(1,100,100), close = item(2,50,50,pane:nil), side = item(3,50,100,pane:81)
        let list = [first,close,side]
        #expect(GlobalNavigation.destination(list,from:first,direction:.up) == nil)
        #expect(GlobalNavigation.destination(list,from:first,direction:.left)?.node == side.node)
    }
    @Test func dynamicSelectionMatchesIdentityBeforeDistance() {
        let old = item(1,120,180), moved = item(1,120,40), near = item(2,110,180)
        let other = item(3,120,180,pane:81)
        #expect(GlobalNavigation.nearest([near,moved,other],to:old)?.node == moved.node)
        #expect(GlobalNavigation.nearest([near,other],to:old)?.node == near.node)
        #expect(GlobalNavigation.nearest([other],to:old) == nil)
    }
    @Test func selectableWithoutReplacingPreset() {
        let options = ButtonAction.pickerActions(installedBundleIdentifiers:[],current:.disabled,
                                                experimentalContinuousRecordingEnabled:false)
        #expect(options.filter{$0 == .globalNavigation}.count == 1)
        #expect(ButtonAction.globalNavigation.isAppInternal)
        let nav = GlobalNavigation()
        #expect(!nav.claims("hid:1",.ok))
        #expect(!nav.handle("hid:1",.up,.press))
    }
}
