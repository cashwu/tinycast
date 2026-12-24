import Testing

@testable import Tinycast

/// This fork leaves the Raycast import page out of the Welcome guide.
@MainActor
@Suite("Onboarding steps")
struct OnboardingStepTests {
    private typealias Step = OnboardingModel.Step

    @Test func goingForwardVisitsEveryPageExceptImport() {
        var visited: [Step] = [.welcome]
        while let next = visited.last?.next, visited.count < 10 { visited.append(next) }
        #expect(visited == [.welcome, .accessibility, .ready])
    }

    @Test func goingBackSkipsImportToo() {
        #expect(Step.ready.previous == .accessibility)
        #expect(Step.accessibility.previous == .welcome)
        #expect(Step.welcome.previous == nil)
    }

    @Test func theProgressDotsMatchTheVisitedPages() {
        #expect(Step.allCases == [.welcome, .accessibility, .ready])
    }
}
