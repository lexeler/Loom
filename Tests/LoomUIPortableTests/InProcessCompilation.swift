import LoomCompiler
import LoomCore
import LoomUI

extension LoomCompilation {
    static func inProcess(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        do {
            let (document, map) = try LoomCompiler.compileWithSourceMap(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID)
            return (try Document(data: document.encoded()), map)
        } catch let error as CompileError {
            if let file = error.file, file != sourceID { throw Failure(message: "\(file):\(error)") }
            throw Failure(message: error.message, line: error.line, column: error.column)
        }
    }

    static func useInProcessCompiler() {
        compile = { try inProcess($0, prelude: $1, libraries: $2, trust: $3) }
        compileWithModules = { try inProcess($0, prelude: $1, libraries: $2, trust: $3, modules: $4, sourceID: $5) }
    }
}
