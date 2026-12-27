import LoomCore

extension Codegen {
    mutating func warnAtNodeSites(_ found: [(node: Int32, message: String)], lint: String) {
        guard !found.isEmpty else { return }
        let sites = Dictionary(recorder.nodeSites.map { ($0.node, $0.site) }, uniquingKeysWith: { $1 })
        var warned: Set<String> = []
        for (index, message) in found {
            var site = sites[index]
            var call = recorder.nodeCalls[Int(index)]
            var component = ""
            while site.map({ $0.file == "prelude" || $0.file?.hasPrefix("prelude/") == true }) ?? true, call >= 0 {
                let symbol = recorder.symbols.calls[Int(call)]
                (site, call, component) = (symbol.site, symbol.parent, symbol.name + " has ")
            }
            guard let site, warned.insert("\(site.description) \(component)\(message)").inserted else { continue }
            var warning = error(component + message, Location(line: site.line, column: site.column))
            warning.file = site.file == sourceID ? nil : site.file
            warnings.append(warning.linted(lint))
        }
    }
}
