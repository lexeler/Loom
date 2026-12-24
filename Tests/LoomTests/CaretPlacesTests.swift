import LoomCore
import XCTest

final class CaretPlacesTests: XCTestCase {
    private func places(_ levels: [Int], base: Int) -> [LoomCaretPlaces.Place] {
        var order = Array(levels.indices)
        for level in stride(from: levels.max() ?? 0, to: 0, by: -1) {
            var at = 0
            while at < order.count {
                let end = order[at...].firstIndex { levels[$0] < level } ?? order.count
                order[at..<end].reverse()
                at = end + 1
            }
        }
        var left = [CGFloat](repeating: 0, count: levels.count)
        for (rank, letter) in order.enumerated() { left[letter] = CGFloat(rank) * 10 }
        let letters = levels.indices.map { index -> LoomCaretPlaces.Letter in
            let isRightToLeft = levels[index] % 2 == 1, (from, to) = (left[index], left[index] + 10)
            return .init(range: index..<index + 1, leading: isRightToLeft ? to : from, trailing: isRightToLeft ? from : to, isRightToLeft: isRightToLeft)
        }
        return LoomCaretPlaces(letters, isRightToLeft: base == 1).places
    }

    private func levels(_ runs: (Int, Int)...) -> [Int] { runs.flatMap { Array(repeating: $0.0, count: $0.1) } }

    func testThePlacesAreThoseOfNSTextView() {
        XCTAssertEqual(places(levels((0, 5), (1, 8), (0, 6)), base: 0).map(\.index), [0, 1, 2, 3, 4, 5, 12, 11, 10, 9, 8, 7, 6, 13, 14, 15, 16, 17, 18, 19])
        XCTAssertEqual(places(levels((1, 5), (2, 5), (1, 9)), base: 1).map(\.index), [19, 18, 17, 16, 15, 14, 13, 12, 11, 10, 6, 7, 8, 9, 5, 4, 3, 2, 1, 0])
        XCTAssertEqual(places(levels((1, 5), (2, 8), (1, 2)), base: 1).map(\.index), [15, 14, 13, 6, 7, 8, 9, 10, 11, 12, 5, 4, 3, 2, 1, 0])
        XCTAssertEqual(places(levels((0, 6), (1, 4)), base: 0).map(\.index), [0, 1, 2, 3, 4, 5, 6, 9, 8, 7, 10])
        XCTAssertEqual(places(levels((0, 3)), base: 0).map(\.index), [0, 1, 2, 3])
        XCTAssertEqual(places(levels((1, 3)), base: 1).map(\.index), [3, 2, 1, 0])
        XCTAssertEqual(places([], base: 0), [])
    }

    func testEveryPlaceIsReachedOnceFromLeftToRight() {
        var state: UInt64 = 7
        func next(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % limit
        }
        for _ in 0..<20_000 {
            let base = next(2)
            var level = base, text: [Int] = []
            for _ in 0..<1 + next(24) {
                if next(3) == 0 { level = max(base, min(base + 4, level + next(3) - 1)) }
                text.append(level)
            }
            let places = places(text, base: base)
            XCTAssertEqual(places.map(\.index).sorted(), Array(0...text.count), "\(text)")
            XCTAssertEqual(places.map(\.x), (0...text.count).map { CGFloat($0) * 10 }, "\(text)")
        }
    }

    func testLettersAtAnyPlaceEndWithSomePlaces() {
        var state: UInt64 = 11
        for _ in 0..<20_000 {
            let letters = (0..<9).map { index -> LoomCaretPlaces.Letter in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let from = CGFloat(state >> 33 & 7), isRightToLeft = state >> 40 & 1 == 1
                return .init(range: index..<index + 1, leading: from, trailing: isRightToLeft ? from - CGFloat(state >> 45 & 3) : from + CGFloat(state >> 45 & 3), isRightToLeft: isRightToLeft)
            }
            let places = LoomCaretPlaces(letters, isRightToLeft: state >> 50 & 1 == 1).places
            XCTAssertEqual(places.count, 10)
            XCTAssertTrue(places.allSatisfy { 0...9 ~= $0.index })
        }
    }

    func testTheNextPlaceIsTheNearestOneOnThatSide() {
        let line = LoomCaretPlaces([.init(range: 0..<2, leading: 0, trailing: 10, isRightToLeft: false), .init(range: 2..<3, leading: 10, trailing: 10, isRightToLeft: false),
                                    .init(range: 3..<4, leading: 10, trailing: 18, isRightToLeft: false)], isRightToLeft: false)
        XCTAssertEqual(line.place(besides: 0, right: true)?.x, 10)
        XCTAssertEqual(line.place(besides: 10, right: true)?.index, 4)
        XCTAssertEqual(line.place(besides: 18, right: true)?.index, 4)
        XCTAssertEqual(line.place(besides: 10, right: false)?.index, 0)
        XCTAssertEqual(line.place(besides: 0, right: false)?.index, 0)
        XCTAssertEqual(line.place(of: 2)?.x, 10)
        XCTAssertNil(line.place(of: 1))
    }
}
