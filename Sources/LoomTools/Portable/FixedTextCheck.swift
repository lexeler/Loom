import LoomCore

enum FixedTextCheck {
    static let name = "fixed-text"
    static let message = "Translated text in a fixed width and height: a longer language wraps to more lines than the frame holds, and they are cut. Drop the fixed height so the text can grow, or end it with .lineLimit(n) where an ellipsis is meant (loom docs text)"

    static func sites(_ document: Document) -> [LoomSourceSite] {
        guard let sites = document.symbols?.nodeSites else { return [] }
        var found: [LoomSourceSite] = [], seen = Set<LoomSourceSite>()
        for (index, node) in document.nodes.enumerated() where node.kind == .text && isBoxed(node.props, document.exprs) {
            guard let site = sites[Int32(index)], site.line > 0, !isLibrary(site.file), seen.insert(site).inserted else { continue }
            found.append(site)
        }
        return found
    }

    private static func isLibrary(_ file: String?) -> Bool {
        guard let file else { return false }
        return file == "prelude" || file.hasPrefix("prelude/") || file.hasPrefix("loom:")
    }

    private static func isBoxed(_ props: [Prop], _ exprs: [Expr]) -> Bool {
        var translated = false, width = false, height = false
        for prop in props {
            switch prop.key {
            case .text: translated = isTranslation(prop.value, exprs)
            case .width: width = isFixed(prop.value)
            case .height: height = isFixed(prop.value)
            case .lineLimit, .truncation, .spans, .grow, .minWidth, .maxWidth, .minHeight, .maxHeight: return false
            default: break
            }
        }
        return translated && width && height
    }

    private static func isTranslation(_ value: PropValue, _ exprs: [Expr]) -> Bool {
        guard case let .expr(index) = value, exprs.indices.contains(Int(index)), case let .call(builtin, _)? = exprs[Int(index)].code.last else { return false }
        return builtin == .l10n || builtin == .l10nPlural
    }

    private static func isFixed(_ value: PropValue) -> Bool {
        guard case let .constant(constant) = value else { return false }
        switch constant {
        case .int, .double: return (constant.asFiniteDouble ?? 0) > 0
        default: return false
        }
    }
}
