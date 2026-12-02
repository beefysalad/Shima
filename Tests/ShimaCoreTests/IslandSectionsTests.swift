import CoreGraphics
import Testing
@testable import ShimaCore
@Suite struct IslandSectionsTests {
    @Test func defaultsPinHomeMusicCalendarEmail() {
        #expect(IslandSections.defaultPins == [.home, .music, .calendar, .email])
        #expect(IslandSections.defaultPins.count <= IslandSections.maxPins)
    }

    @Test func normalizingOrdersDedupesAndCaps() {
        #expect(IslandSections.normalized([.email, .home, .home]) == [.home, .email])
        #expect(IslandSections.normalized(IslandTab.allCases).count == IslandSections.maxPins)
        #expect(IslandSections.normalized([]) == IslandSections.defaultPins)
    }

    @Test func visibleAddsTheOpenSectionInOrder() {
        let pins: [IslandTab] = [.home, .music, .calendar, .email]
        #expect(IslandSections.visible(pins: pins, selected: .camera) == [.home, .music, .camera, .calendar, .email])
        #expect(IslandSections.visible(pins: pins, selected: .music) == pins)
        #expect(IslandSections.visible(pins: pins, selected: .camera).count <= 5)
    }

    @Test func hiddenAreTheSectionsWithoutAnIcon() {
        #expect(IslandSections.hidden(pins: IslandSections.defaultPins, selected: .music) == [.camera, .focus])
        #expect(IslandSections.hidden(pins: IslandSections.defaultPins, selected: .camera) == [.focus])
    }

    @Test func togglingRespectsTheCapAndKeepsOnePin() {
        let full = IslandSections.defaultPins
        #expect(IslandSections.toggled(full, .camera) == full)
        #expect(IslandSections.toggled(full, .email) == [.home, .music, .calendar])
        #expect(IslandSections.toggled([.home, .email], .camera) == [.home, .camera, .email])
        #expect(IslandSections.toggled([.music], .music) == [.music])
    }

    @Test func neighborStopsAtTheEnds() {
        #expect(IslandSections.neighbor(of: .home, step: -1) == nil)
        #expect(IslandSections.neighbor(of: .home, step: 1) == .music)
        #expect(IslandSections.neighbor(of: .music, step: 1) == .camera)
        #expect(IslandSections.neighbor(of: IslandTab.allCases.last!, step: 1) == nil)
    }

    @Test func directionFollowsSectionOrder() {
        #expect(IslandSections.direction(from: .music, to: .email) == 1)
        #expect(IslandSections.direction(from: .email, to: .home) == -1)
    }

    @Test func storageRoundTripsAndToleratesJunk() {
        let pins: [IslandTab] = [.home, .camera, .email]
        #expect(IslandSections.decode(IslandSections.encode(pins)) == pins)
        #expect(IslandSections.decode(nil) == IslandSections.defaultPins)
        #expect(IslandSections.decode("nope,,") == IslandSections.defaultPins)
        #expect(IslandSections.decode("email,music,zzz") == [.music, .email])
    }
}

@Suite struct ScrollStepperTests {
    @Test func smallDeltasAddUpToOneStep() {
        var s = ScrollStepper()
        #expect(s.feed(delta: 15, at: 0) == nil)
        #expect(s.feed(delta: 15, at: 0.02) == nil)
        #expect(s.feed(delta: 15, at: 0.04) == 1)
    }

    @Test func upwardSwipeStepsBackwards() {
        var s = ScrollStepper()
        #expect(s.feed(delta: -60, at: 0) == -1)
    }

    @Test func theRestOfASwipeIsSwallowedByTheLock() {
        var s = ScrollStepper()
        #expect(s.feed(delta: 60, at: 0) == 1)
        #expect(s.feed(delta: 60, at: 0.1) == nil)
        #expect(s.feed(delta: 60, at: 0.3) == nil)
        #expect(s.feed(delta: 60, at: 0.6) == 1)
    }

    @Test func aPauseDropsTheLeftover() {
        var s = ScrollStepper()
        #expect(s.feed(delta: 30, at: 0) == nil)
        #expect(s.feed(delta: 30, at: 1) == nil)
        #expect(s.feed(delta: 5, at: 1.01) == nil)
    }

    @Test func reversingDirectionCancelsProgress() {
        var s = ScrollStepper()
        #expect(s.feed(delta: 30, at: 0) == nil)
        #expect(s.feed(delta: -30, at: 0.02) == nil)
        #expect(s.feed(delta: 30, at: 0.04) == nil)
    }
}

@Suite struct HeaderSlotLayoutTests {
    private let notch = CGRect(x: (440 - 179) / 2, y: 0, width: 179, height: 32)

    @Test func fiveSlotsFitLeftOfTheNotchWithoutOverlap() {
        let slots = (0..<5).map { NowPlayingLayout.tabRect(slot: $0) }
        for (a, b) in zip(slots, slots.dropFirst()) { #expect(a.maxX <= b.minX) }
        for slot in slots { #expect(!slot.intersects(notch)) }
        #expect(slots[0] == NowPlayingLayout.tabRect(.home))
    }

    @Test func dotsButtonSitsBetweenTheNotchAndTheGear() {
        let more = NowPlayingLayout.moreButton, gear = NowPlayingLayout.settingsButton
        #expect(more.maxX <= gear.minX)
        #expect(more.minX > notch.maxX + 40)
        #expect(more.minX >= 370) // the equalizer ends about x 367
    }

    @Test func theGridStaysInsideTheIsland() {
        let grid = NowPlayingLayout.moreGrid(count: IslandTab.allCases.count)
        #expect(grid.minX >= 0 && grid.maxX <= IslandLayout.expanded.width)
        #expect(grid.maxY <= IslandLayout.expanded.height)
        #expect(grid.minY >= 32)
    }
}

@Suite @MainActor struct SectionSelectionTests {
    @Test func steppingMovesOneSectionAndRecordsTheDirection() {
        let state = AppState()
        state.mode = .expanded
        #expect(state.step(1)); #expect(state.selectedTab == .camera); #expect(state.tabDirection == 1)
        #expect(state.step(-1)); #expect(state.selectedTab == .music); #expect(state.tabDirection == -1)
    }

    @Test func steppingPastTheEndsDoesNothing() {
        let state = AppState()
        state.mode = .expanded
        state.select(.home)
        #expect(!state.step(-1)); #expect(state.selectedTab == .home)
        state.select(IslandTab.allCases.last!)
        #expect(!state.step(1))
    }

    @Test func theGridClosesWhenASectionIsPickedOrTheIslandCloses() {
        let state = AppState()
        state.mode = .expanded
        state.moreOpen = true
        state.select(.email)
        #expect(!state.moreOpen)
        state.moreOpen = true
        state.mode = .collapsed
        #expect(!state.moreOpen)
        #expect(state.selectedTab == .music)
    }

    @Test func peekHoverStillOpensTheItsTargetTab() {
        let state = AppState()
        state.select(.email)
        #expect(state.selectedTab == .email)
    }
}

@Suite @MainActor struct PinnedTabsSettingsTests {
    func make(_ stored: [String: String] = [:]) -> (SettingsModel, AppState, InMemoryPreferenceStorage) {
        let state = AppState(), storage = InMemoryPreferenceStorage(stored)
        let model = SettingsModel(state: state, store: SettingsStore(storage: storage), loginItems: FakeLoginItemService(status: .notFound),
                                  versionText: "v", readSigning: { .adHoc })
        return (model, state, storage)
    }

    @Test func defaultsReachTheIslandState() {
        let (model, state, _) = make()
        #expect(model.pinnedTabs == IslandSections.defaultPins)
        #expect(state.pinnedTabs == IslandSections.defaultPins)
    }

    @Test func storedPinsAreRestored() {
        let (_, state, _) = make([SettingsStore.pinnedTabsKey: "home,camera"])
        #expect(state.pinnedTabs == [.home, .camera])
    }

    @Test func unpinningPersistsAndPinningPastTheCapIsRefused() {
        let (model, state, storage) = make()
        model.togglePinned(.email)
        #expect(state.pinnedTabs == [.home, .music, .calendar])
        #expect(storage.values[SettingsStore.pinnedTabsKey] == "home,music,calendar")
        model.togglePinned(.camera)
        #expect(state.pinnedTabs == [.home, .music, .camera, .calendar])
        let writes = storage.writes
        model.togglePinned(.email)
        #expect(state.pinnedTabs.count == IslandSections.maxPins)
        #expect(storage.writes == writes)
    }
}

@Suite struct SectionGridCellTests {
    @Test func cellsSitInsideTheGridInSectionOrder() {
        let count = IslandTab.allCases.count
        let grid = NowPlayingLayout.moreGrid(count: count)
        for index in 0..<count {
            let cell = NowPlayingLayout.moreCellRect(index: index, count: count)
            #expect(grid.contains(cell))
        }
        let first = NowPlayingLayout.moreCellRect(index: 0, count: count), fourth = NowPlayingLayout.moreCellRect(index: 3, count: count)
        #expect(first.minX == fourth.minX && fourth.minY > first.minY)
    }
}
