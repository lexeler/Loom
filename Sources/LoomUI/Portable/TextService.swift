enum LoomTextService {
    static func isAccepted(sends: Bool?, returns: Bool?, hasSelection: Bool, isEditable: Bool) -> Bool {
        guard sends != nil || returns != nil else { return false }
        if let sends, !(sends && hasSelection) { return false }
        if let returns, !(returns && isEditable) { return false }
        return true
    }
}
