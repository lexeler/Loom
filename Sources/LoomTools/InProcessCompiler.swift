import Foundation
import LoomCompiler
import LoomCore
import LoomUI

extension LoomCompilation {
    public static func inProcess(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        try inProcess(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID, moduleParseCache: nil, shaderError: { LoomShaders.compileError($0) })
    }

    public static func useInProcessCompiler() {
        useCompiler { LoomShaders.compileError($0) }
    }
}
