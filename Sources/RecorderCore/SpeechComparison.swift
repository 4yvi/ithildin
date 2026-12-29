import IthildinKit

/// How the models did on the same Russian recordings. `scripts/speech-chart.py` draws the same numbers for the README.
public enum SpeechComparison {
    public enum Grade: Equatable, Sendable { case best, fair, poor }

    public struct Result: Equatable, Sendable {
        public var name: String
        /// Nil for one that is there only to compare.
        public var model: SpeechModel?
        /// How many words differ from what most of the others have heard.
        public var percent: Double
        /// For 50 minutes of sound.
        public var seconds: Int
        /// Of the model as a whole.
        public var grade: Grade
    }

    public static let results = [
        Result(name: "GigaAM v4", model: .giga, percent: 6.5, seconds: 40, grade: .best),
        Result(name: "TinyASR", model: nil, percent: 10.8, seconds: 34, grade: .fair),
        Result(name: "Whisper", model: .whisper, percent: 12.9, seconds: 135, grade: .fair),
        Result(name: "Apple", model: .apple, percent: 25.1, seconds: 107, grade: .poor)
    ]

    /// Of one bar.
    public static let cells = 20
    static let percentPerCell = 1.25, secondsPerCell = 7.0

    public static func percentCells(_ result: Result) -> Int { Int((result.percent / percentPerCell).rounded()) }
    public static func timeCells(_ result: Result) -> Int { Int((Double(result.seconds) / secondsPerCell).rounded()) }

    /// Each column is judged by itself.
    public static func percentGrade(_ result: Result) -> Grade { grade(result.percent, among: results.map(\.percent)) }
    public static func timeGrade(_ result: Result) -> Grade { grade(result.seconds, among: results.map(\.seconds)) }

    private static func grade<Value: Comparable>(_ value: Value, among all: [Value]) -> Grade {
        value == all.min() ? .best : value == all.max() ? .poor : .fair
    }

    /// The size of the download in millions of bytes. Nil when there is none.
    public static func megabytes(_ model: SpeechModel) -> Int? {
        switch model {
        case .whisper: Int(ModelCatalog.whisper.bytes / 1_000_000)
        case .giga: Int(ModelCatalog.giga.map(\.bytes).reduce(0, +) / 1_000_000)
        case .apple: nil
        }
    }
}
