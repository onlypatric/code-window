import Foundation

/// Where the person was before each jump, to go back and forward like in a
/// browser.
struct JumpHistory {
    struct Place: Equatable {
        var url: URL
        var location: Int
    }

    private(set) var back: [Place] = []
    private(set) var forward: [Place] = []

    mutating func willJump(from place: Place?) {
        guard let place, back.last != place else { return }
        back.append(place)
        if back.count > 100 { back.removeFirst() }
        forward = []
    }

    mutating func goBack(from place: Place?) -> Place? {
        guard let target = back.popLast() else { return nil }
        if let place { forward.append(place) }
        return target
    }

    mutating func goForward(from place: Place?) -> Place? {
        guard let target = forward.popLast() else { return nil }
        if let place { back.append(place) }
        return target
    }
}
