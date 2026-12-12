import Foundation
import Testing
@testable import OpenBotCore

struct NotchGeometryTests {
    @Test func compactFacesStayInsideTheTwoMenuBarAreas() {
        let left = CGRect(x: 0, y: 950, width: 663.5, height: 32)
        let right = CGRect(x: 848.5, y: 950, width: 663.5, height: 32)
        let layout = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                   left: left, right: right, safeTop: 32, menuHeight: 33)
        let compact = layout.frame(expanded: false)
        #expect(compact.maxY == 982)
        #expect(compact.minY == 950)
        #expect(compact.minX + layout.wing == left.maxX)
        #expect(compact.maxX - layout.wing == right.minX)
        let expanded = layout.frame(expanded: true)
        #expect(expanded.midX == compact.midX)
        #expect(expanded.maxY == compact.maxY)
        #expect(expanded.minY < compact.minY)
    }

    @Test func fallbackUsesTheActualDisplayOriginAndMenuHeight() {
        let layout = NotchGeometry(screen: CGRect(x: -187, y: 982, width: 1920, height: 1080),
                                   left: nil, right: nil, safeTop: 0, menuHeight: 24)
        let compact = layout.frame(expanded: false)
        #expect(compact.maxY == 2062)
        #expect(compact.midX == 773)
        #expect(compact.height == 24)
    }
}
