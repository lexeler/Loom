import Foundation
import LoomWireBytes

extension LoomFuzz {
    static let zstandardCorpus: [(size: Int, frame: Data)] = [
        (57, "KLUv/YRWOQAAAMwAAPEaBqBggmbB8ndgTKDDAQIBgRSkQEMgoIQxAAB9fX0aGhrxLr/N"),
        (75, "KLUv/cRASwAAAAAAAAAEAQAZVA0gQBIZH6YAfAAIIBSEyMENyUJXqAEQAHMBMECwrnUAABBL7AT8PEEMYBcgA7wChrwdlw=="),
        (215, "KLUv/eTXAAAAAAAAAAAAACQCAEYEChOwJRkO+AiHYRgGoA9ANUmS5BQ/AwAEAAMAN/8fz25WB/vOnz+jdwMCqBTgfwIG3H8TGJh/FKCAAX//AfQDgCFADQEAg8cF//udYW0JO7/WLdeX4b//H/7XvTv5eAEBXBYFdgACE8KyhQ=="),
        (272, "KLUv/YQcEAEAAAAAAAAAAAQCAI4KQAoACeDpaNGqEQBwPgYABgAHAO///+/7P//9t///P9v3/4/bfwfv9///3n8CKBOwgf8UMGD+AxIAyglgIAX1AACLBVAAAwADAAQA//9///9/9x3/B3/f/wEBVAAGAkZGbu7p"),
        (208, "KLUv/eTQAAAAAAAAAJQBANYDChOgpSDpo/7/2ev+f16s/+8bd2hUAwAEAAMAd/8H+3DoDs9/HolecwEBVBgEAP0B7QEAbwbABgAFAAUABgBfN+Pr6d9c/9UOCeutj5ej3zjW9RcCqBTgfwIGfP8BE7CB/xSAgAH//89/NrIuABgCBKpZ2gE="),
        (482, "KLUv/cQu4gEAAAAAAADlBQAJp4CPqOAPIMQYpHIPcNsaRuSDxE0HSWGxwgBM4dtfbVcYRSQKpgKl4CM6AglyxdvhEuzGGyzygiQtTHAGYQ/OaX0vycfXj38Ew11kcB5O+d+658p3hnBsMMfoIVoNXTjuzA0Q7CmZmYEf9WoXgSfb03XEGZC2IAYOgCN71BD6JvaJTgZbc7bksfUAjPWijbtwsiADUW4yqZb1qdEt3KHQ1ANNsCZzKQLcnh0t7hy5iXFh9EhgsVAxBpBLAeyV31c=")
    ].compactMap { size, text in Data(base64Encoded: text).map { (size, $0) } }

    static func executeZstandard(_ data: Data) {
        for size in [0] + zstandardCorpus.map(\.size) {
            guard let output = LoomZstandard.frames([UInt8](data)[...], expected: size) else { continue }
            precondition(output.count == size)
            precondition(LoomZstandard.frames([UInt8](data + data)[...], expected: size * 2) == output + output)
        }
    }
}
