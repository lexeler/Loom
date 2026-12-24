import Foundation
@_spi(LoomTools) import LoomCore
import LoomCompiler
@_spi(LoomTools) import LoomUI

extension LoomContractTests {
    static func makeHost(_ document: Document) -> LoomContractHost {
        viewHost(document) { $0.shapesOffMain = false }
    }

    static func check(_ contract: LoomComponentContract, reference: ((String) throws -> Document)?,
                      compile: (String) throws -> Document) throws -> Outcome {
        try check(contract, reference: reference, compile: compile, makeHost: makeHost)
    }

    static func exercise(_ contract: LoomComponentContract, compile: (String) throws -> Document) throws -> Outcome {
        try exercise(contract, compile: compile, makeHost: makeHost)
    }

    static func runSample(_ contract: LoomComponentContract, compile: (String) throws -> Document) throws -> Outcome {
        try runSample(contract, compile: compile, makeHost: makeHost)
    }

    public static func run(_ contracts: [String: LoomComponentContract], prelude: String, reference: String? = nil) throws -> [String: Any] {
        try run(contracts, prelude: prelude, reference: reference, makeHost: makeHost)
    }
}

extension LoomAgentTools {
    func contractTest(_ input: [String: Any]) throws -> [String: Any] {
        guard let name = input["component"] as? String, let contract = previewContracts[name] else { throw LoomToolError("Unknown component") }
        let key = input["skin"] as? String ?? "builtin"
        let skin = try previewSkins?()[key]?()
        guard key == "builtin" || skin != nil else { throw LoomToolError("Unknown skin") }
        let result = try LoomContractTests.check(contract, reference: { try self.compile($0, id: nil, useCurrentSource: false) }) {
            try self.compile($0, id: nil, useCurrentSource: false, prelude: skin?.prelude)
        }
        return ["passed": result.failures.isEmpty, "failures": result.failures, "frames": result.frames, "conditional": result.conditional, "fired": result.fired.sorted()]
    }
}
