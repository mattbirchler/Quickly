/// A tap opens immediately (or closes an existing launcher on release).
/// Only a press that survives the hold threshold owns the microphone.
public struct LauncherPress {
    public enum Action: Equatable { case open, close, start, finish, none }
    private enum State { case up, opening, closing, holding, cancelled }
    private var state = State.up

    public init() {}

    public mutating func press(isOpen: Bool) -> Action {
        guard state == .up else { return .none }
        state = isOpen ? .closing : .opening
        return isOpen ? .none : .open
    }

    public mutating func hold() -> Action {
        guard state == .opening || state == .closing else { return .none }
        state = .holding
        return .start
    }

    public mutating func release() -> Action {
        defer { state = .up }
        switch state {
        case .closing: return .close
        case .holding: return .finish
        default: return .none
        }
    }

    public mutating func cancel() {
        if state != .up { state = .cancelled }
    }
}
