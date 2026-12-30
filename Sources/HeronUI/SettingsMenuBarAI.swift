import HeronCore

/// The limits in the menu bar, as Settings › Menu Bar's AI Usage pop-up and the AI card's list
/// arrange them. Everything is stored in `AppSettings.aiUsage`.
enum AIMenuBarLimits {
    /// The chosen limits first, in their order, then the others in account order.
    static func listOrder(_ lines: [AILimitLine], chosen: [String]) -> [AILimitLine] {
        chosen.compactMap { id in lines.first { $0.id == id } } + lines.filter { !chosen.contains($0.id) }
    }

    /// The limits grouped by account, in account order (the checklist's groups).
    static func groups(_ lines: [AILimitLine]) -> [(account: AIAccount, lines: [AILimitLine])] {
        var result: [(account: AIAccount, lines: [AILimitLine])] = []
        for line in lines {
            if let i = result.firstIndex(where: { $0.account.id == line.account.id }) { result[i].lines.append(line) } else { result.append((line.account, [line])) }
        }
        return result
    }
}
