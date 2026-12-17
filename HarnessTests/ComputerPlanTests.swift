import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ComputerPlanTests: XCTestCase {
    private func step(_ text: String, _ status: String) -> ComputerTodoStep {
        ComputerTodoStep(description: text, status: status)
    }

    func testNoPlanRendersNothing() {
        XCTAssertTrue(ComputerPlan.steps(from: nil).isEmpty)
        XCTAssertTrue(ComputerPlan.steps(from: []).isEmpty)
        XCTAssertNil(ComputerPlan.progressLine([]))
        XCTAssertNil(ComputerPlan.currentTitle([]))
    }

    func testStepsMapToDoneCurrentUpcoming() {
        let steps = ComputerPlan.steps(from: [
            step("Read the charge path", "completed"),
            step("Thread the key", "in_progress"),
            step("Run the tests", "pending"),
        ])
        XCTAssertEqual(steps.map(\.state), [.done, .current, .upcoming])
        XCTAssertEqual(steps[1].title, "Thread the key")
        XCTAssertEqual(ComputerPlan.doneCount(steps), 1)
        XCTAssertEqual(ComputerPlan.progressLine(steps), "1 of 3")
        XCTAssertEqual(ComputerPlan.currentTitle(steps), "Thread the key")
    }

    func testOnlyTheFirstInProgressStepIsCurrent() {
        let steps = ComputerPlan.steps(from: [
            step("a", "in_progress"),
            step("b", "in_progress"),
        ])
        XCTAssertEqual(steps.map(\.state), [.current, .upcoming])
        XCTAssertEqual(steps.filter(\.isCurrent).count, 1)
    }

    func testStatusIsCaseInsensitiveAndUnknownReadsAsUpcoming() {
        let steps = ComputerPlan.steps(from: [
            step("a", "COMPLETED"),
            step("b", "weird"),
        ])
        XCTAssertEqual(steps.map(\.state), [.done, .upcoming])
    }

    func testTitlesAreTrimmed() {
        let steps = ComputerPlan.steps(from: [step("  Run the tests  ", "pending")])
        XCTAssertEqual(steps[0].title, "Run the tests")
    }

    func testShortPlansShowEverything() {
        let steps = ComputerPlan.steps(from: [
            step("a", "completed"), step("b", "in_progress"),
        ])
        XCTAssertEqual(ComputerPlan.window(steps).count, 2)
    }

    func testLongPlansWindowAroundTheCurrentStep() {
        let raw = (0..<10).map { index in
            step("step \(index)", index < 6 ? "completed" : index == 6 ? "in_progress" : "pending")
        }
        let steps = ComputerPlan.steps(from: raw)
        let window = ComputerPlan.window(steps)
        XCTAssertEqual(window.count, ComputerPlan.visibleSteps)
        XCTAssertTrue(window.contains(where: \.isCurrent), "The current step stays visible")
        XCTAssertEqual(window.first?.title, "step 4")
        XCTAssertEqual(window.last?.title, "step 8")
    }

    func testWindowAtTheEndDoesNotRunPastTheList() {
        let raw = (0..<8).map { index in
            step("step \(index)", index < 7 ? "completed" : "in_progress")
        }
        let window = ComputerPlan.window(ComputerPlan.steps(from: raw))
        XCTAssertEqual(window.last?.title, "step 7")
        XCTAssertEqual(window.count, ComputerPlan.visibleSteps)
    }
}
