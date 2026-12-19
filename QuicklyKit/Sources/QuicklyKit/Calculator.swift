import Foundation

/// Math and unit conversion typed into the launcher.
public enum Calculator {
    public struct Answer: Sendable, Equatable {
        /// What the row shows: "= 45.36".
        public let display: String
        /// What Return copies: "45.36".
        public let copyable: String
    }

    public static func answer(for input: String) -> Answer? {
        nil
    }
}
