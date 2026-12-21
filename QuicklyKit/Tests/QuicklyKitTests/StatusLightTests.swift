import Testing
@testable import QuicklyKit

struct StatusLightTests {
    @Test func theLogoIsPlainWhenNothingIsHappening() {
        let light = StatusLight()
        #expect(light.ring == .ready && light.showsPointer && !light.needsYou)
        #expect(light.label == "Quickly")
    }

    @Test func theRingShowsTheMostPressingThing() {
        #expect(StatusLight(listening: true, broken: true, countdown: 0.5, building: true).ring == .listening)
        #expect(StatusLight(broken: true, countdown: 0.5, building: true).ring == .broken)
        #expect(StatusLight(countdown: 0.5, building: true).ring == .counting(left: 0.5))
        #expect(StatusLight(building: true).ring == .building)
    }

    @Test func thePointerStepsAsideUntilItIsNeeded() {
        #expect(!StatusLight(building: true).showsPointer)
        #expect(!StatusLight(countdown: 0.5).showsPointer)
        #expect(StatusLight(building: true, waiting: true).showsPointer)
        #expect(StatusLight(countdown: 0.5, waiting: true).showsPointer)
        #expect(StatusLight(broken: true).needsYou)
    }

    @Test func aCountdownStaysInRangeAndSettlesIntoSteps() {
        #expect(StatusLight(countdown: 1.4).ring == .counting(left: 1))
        #expect(StatusLight(countdown: -1).ring == .counting(left: 0))
        #expect(StatusLight(countdown: 0.5001) == StatusLight(countdown: 0.51))
    }

    @Test func voiceOverHearsBothHalves() {
        #expect(StatusLight(building: true, waiting: true).label == "Quickly: building a skill, waiting for you")
        #expect(StatusLight(broken: true).label == "Quickly: something didn’t work")
    }
}
