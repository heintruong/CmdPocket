import Testing
@testable import CmdPocketKit

private func run(_ frames: [(Int, Double)]) -> [SwipeRecognizer.Event] {
    var r = SwipeRecognizer()
    return frames.compactMap { r.feed(touchCount: $0.0, meanX: $0.1) }
}

@Test func swipeRightOpensStepsAndCommits() {
    let e = run([(3, 0.30), (3, 0.35), (3, 0.41), (3, 0.47), (3, 0.52), (2, 0.5), (0, 0)])
    #expect(e == [.begin(forward: true), .step(forward: true), .end])
}

@Test func swipeLeftGoesBackwardAndCanReverse() {
    let e = run([(3, 0.70), (3, 0.59), (3, 0.48), (3, 0.60), (4, 0.6)])
    #expect(e == [.begin(forward: false), .step(forward: false), .step(forward: true), .end])
}

@Test func swipeIgnoresSmallMovesAndOtherFingerCounts() {
    #expect(run([(3, 0.50), (3, 0.55), (3, 0.52), (0, 0)]).isEmpty)          // jitter: no HUD, no commit
    #expect(run([(2, 0.1), (2, 0.5), (4, 0.1), (4, 0.6)]).isEmpty)           // 2 or 4 fingers never start
    // lifting to 2 resets the anchor: travel does not carry over
    #expect(run([(3, 0.30), (3, 0.37), (2, 0.37), (3, 0.37), (3, 0.40)]).isEmpty)
}

@Test func swipeCanStartAgainAfterCommit() {
    let e = run([(3, 0.3), (3, 0.45), (0, 0), (3, 0.5), (3, 0.35), (1, 0)])
    #expect(e == [.begin(forward: true), .end, .begin(forward: false), .end])
}
