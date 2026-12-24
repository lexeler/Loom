import Foundation
import LoomCore

final class StepSliderBox {
    struct Key: Equatable {
        let titles: [String]
        let markers: [CGFloat]
    }

    let key: Key
    let titles: [TextBox]
    let markers: [TextBox]

    init(key: Key, titles: [TextBox], markers: [TextBox]) {
        self.key = key
        self.titles = titles
        self.markers = markers
    }
}

extension TextSystem {
    func stepSliderBox(_ e: Element) -> StepSliderBox {
        let key = StepSliderBox.Key(titles: e.style.stepsTitled ? LoomStepOption.read(e.style.steps).map(\.title) : [], markers: LoomStepOption.markers(e.style.markers))
        if let b = e.textLayout as? StepSliderBox, b.key == key { return b }
        func text(_ string: String, size: CGFloat) -> TextBox {
            box(for: TextKey(text: string, font: FontSpec(size: size), lineLimit: 1, align: .start, strike: false, underline: false))
        }
        let b = StepSliderBox(key: key, titles: key.titles.map { text($0, size: 12) }, markers: key.markers.map { text("A", size: $0) })
        e.textLayout = b
        return b
    }
}
