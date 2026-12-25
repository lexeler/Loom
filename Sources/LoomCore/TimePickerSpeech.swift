public struct LoomTimePickerSpeech: Equatable {
    public struct Field: Equatable {
        public let label: String
        public let value: String
    }

    private static let units = ["Hours", "Minutes", "Seconds"]

    public let label: String
    public let value: String
    public let fields: [Field]

    public init(_ time: LoomTimeValue, label: String, localized: (String) -> String?) {
        func name(_ word: String) -> String { LoomAppText("VoiceOver.Common." + word, word).text(localized) }
        self.label = label.isEmpty ? name("Time") : label
        value = time.digits.joined(separator: ":")
        fields = zip(Self.units, time.fields).map { Field(label: name($0), value: String($1)) }
    }

    public func field(_ index: Int) -> Field? { fields.indices.contains(index) ? fields[index] : nil }
}
