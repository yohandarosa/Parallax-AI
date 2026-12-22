/// Only continuous background motion opts in. A static scene still suspends its display link.
struct IdleFrameRate {
    private var idleSince: Double?
    private(set) var limit: Float?

    mutating func update(now: Double, eligible: Bool) {
        guard eligible else {
            idleSince = nil
            limit = nil
            return
        }
        let start = idleSince ?? now
        idleSince = start
        let elapsed = now - start
        limit = elapsed >= 6 ? 15 : elapsed >= 3 ? 30 : nil
    }

    func timeStep(_ elapsed: Double) -> Float {
        // A 15 Hz frame takes longer than the normal 50 ms stall cap.
        let maximum = limit == 15 ? 0.1 : 0.05
        return Float(max(1.0 / 240.0, min(maximum, elapsed)))
    }
}
