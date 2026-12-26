import Testing
@testable import RecorderCore

struct RetryPlanTests {
    @Test func theMicrophoneIsLookedForForEver() {
        var plan = RetryPlan(limit: nil)
        #expect((0..<8).map { plan.pause(at: Double($0)) } == [1, 2, 4, 8, 16, 30, 30, 30])
        for _ in 0..<5000 { #expect(plan.pause(at: 100) == 30) }
    }

    @Test func aStreamIsGivenUpAfterThreeTries() {
        var plan = RetryPlan(limit: 3)
        // It begins every time, but does not last.
        for time in [10.0, 20, 30] {
            plan.works(at: time - 1)
            #expect(plan.pause(at: time) != nil)
        }
        #expect(plan.pause(at: 31) == nil)
        plan.reset()
        #expect(plan.pause(at: 32) == 1)
        // Told every second, as the microphone does.
        for time in 40...100 { plan.works(at: Double(time)) }
        #expect(plan.pause(at: 101) == 1 && plan.failures == 1)
    }
}
