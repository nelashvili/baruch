import Foundation

/// Finds a long number that is split by any of the marks that people write numbers with: found_facts.blood in Swift. It answers when the core
/// fails, and stays for one release.
struct SplitNumber {
    /// Seven digits or more, as in 050.123.4567 or (050) 123/4567, that aren't only dates, years, prices and versions. What could be either
    /// counts as private.
    static func isIn(_ text: String) -> Bool {
        text.map(mark).split(separator: 0).contains { part in
            guard let first = part.firstIndex(where: isFigure), let last = part.lastIndex(where: isFigure) else { return false }
            let number = SplitNumber(codes: Array(part[first...last]))
            let digits = number.codes.count(where: isFigure)
            return digits >= 7 && digits < number.codes.count && !number.isHarmless
        }
    }

    private static let (space, hyphen, point, comma, slash, bracket) = (code(" "), code("-"), code("."), code(","), code("/"), code("("))
    private static func code(_ mark: Unicode.Scalar) -> UInt32 { mark.value }

    /// A digit as it is, one mark for all that look or work alike, and 0 for what ends a number.
    private static func mark(_ character: Character) -> UInt32 {
        let first = character.unicodeScalars.first!.value
        if character.isNumber { return first }
        if character.isWhitespace { return space }
        return switch first {
        case 0x2D, 0x5BE, 0x2010...0x2015, 0x2212, 0xFE58, 0xFE63, 0xFF0D: hyphen
        case 0x2E, 0xB7, 0x2022, 0xFF0E: point
        case 0x2C, 0x60C, 0x66B, 0x66C, 0x3001, 0xFF0C: comma
        case 0x2F, 0x5C, 0x2044, 0xFF0F: slash
        case 0x28, 0x29, 0x5B, 0x5D, 0x5F, 0xFF08, 0xFF09: bracket
        // Those that nobody sees, as next to numbers in Hebrew.
        case 0xAD, 0x61C, 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060, 0x2066...0x2069, 0xFEFF: space
        default: 0
        }
    }

    private static func isFigure(_ code: UInt32) -> Bool { ![0, space, hyphen, point, comma, slash, bracket].contains(code) }

    private var codes: [UInt32]
    private func isFigure(_ at: Int) -> Bool { codes.indices.contains(at) && Self.isFigure(codes[at]) }
    private func has(_ mark: UInt32, at: Int) -> Bool { codes.indices.contains(at) && codes[at] == mark }

    /// Where the next one can begin, after so many prices. One right after a comma or slash has to be a date after a date, as in 2025/2026:
    /// 050,123 is one number.
    private struct Begin: Hashable { var amounts: Int, isClose: Bool }

    /// Whether all of it is dates and years, and at most two prices or versions.
    private var isHarmless: Bool {
        var begins: [Int: Set<Begin>] = [0: [Begin(amounts: 0, isClose: false)]]
        for at in codes.indices {
            for begin in begins[at] ?? [] {
                for isDate in [true, false] {
                    let amounts = begin.amounts + (isDate ? 0 : 1)
                    if amounts > 2 || begin.isClose && !isDate { continue }
                    for end in isDate ? dateEnds(at) : amountEnds(at) {
                        if end == codes.count { return true }
                        if isFigure(end) { continue }
                        let next = codes[end...].firstIndex(where: Self.isFigure)!
                        let isApart = codes[end..<next].contains { ![Self.point, Self.comma, Self.slash].contains($0) }
                        if isApart || isDate && codes[end] != Self.point { begins[next, default: []].insert(Begin(amounts: amounts, isClose: !isApart)) }
                    }
                }
            }
        }
        return false
    }

    /// Nil for digits that aren't 0 to 9, which no price or version here has.
    private func number(_ range: Range<Int>) -> Int? { Int(String(codes[range].map { Character(Unicode.Scalar($0)!) })) }
    private func isYear(_ at: Int) -> Bool { (0..<4).allSatisfy { isFigure(at + $0) } && [[0x31, 0x39], [0x32, 0x30]].contains(Array(codes[at..<at + 2])) }

    /// Where a date or a year can end: 2026, 2026-12-16 or 16-12-2026, and with points and slashes, whichever of day and month is first.
    private func dateEnds(_ at: Int) -> [Int] {
        /// Where this mark and one or two digits end.
        func small(_ at: Int, _ mark: UInt32) -> [Int] {
            guard has(mark, at: at) else { return [] }
            return [2, 3].map { at + $0 }.filter { end in (at + 1..<end).allSatisfy(isFigure) && isSmall(at + 1..<end, mark) }
        }
        func isSmall(_ range: Range<Int>, _ mark: UInt32) -> Bool { mark == Self.hyphen || number(range).map { $0 <= 31 } ?? false }
        var ends = isYear(at) ? [at + 4] : []
        for mark in [Self.hyphen, Self.point, Self.slash] {
            if isYear(at) { ends += small(at + 4, mark).flatMap { small($0, mark) } }
            for end in [at + 1, at + 2] where (at..<end).allSatisfy(isFigure) && isSmall(at..<end, mark) {
                ends += small(end, mark).filter { has(mark, at: $0) && isYear($0 + 1) }.map { $0 + 5 }
            }
        }
        return ends
    }

    /// The digits from here to the next mark, or nil if there are more than six or they aren't written as a number: 0 or without a 0 at the start.
    private func plainEnd(_ at: Int) -> Int? {
        let end = (at..<codes.count).first { !isFigure($0) } ?? codes.count
        guard end > at, end <= at + 6, number(at..<end) != nil, codes[at] != 0x30 || end == at + 1 else { return nil }
        return end
    }

    /// Where a price or a version that starts here can end.
    private func amountEnds(_ at: Int) -> [Int] {
        guard let first = plainEnd(at) else { return [] }
        /// Where this mark and one or two last digits end.
        func cents(_ at: Int, _ mark: UInt32) -> [Int] {
            guard has(mark, at: at), isFigure(at + 1) else { return [] }
            let end = isFigure(at + 2) ? at + 3 : at + 2
            return isFigure(end) || number(at + 1..<end) == nil ? [] : [end]
        }
        // 12500.75
        var ends = cents(first, Self.comma) + cents(first, Self.point)
        // 1,250,000 or 1.250.000, without the thousands that are 0 no longer than eight digits. With points seven: identity cards look like that.
        for (mark, other, most) in [(Self.comma, Self.point, 8), (Self.point, Self.comma, 7)] where first <= at + 3 && codes[at] != 0x30 {
            var end = first, digits = first - at, said = digits
            while has(mark, at: end), (1...3).allSatisfy({ isFigure(end + $0) }), !isFigure(end + 4), let next = number(end + 1..<end + 4) {
                digits += 3
                if next > 0 { said = digits }
                end += 4
            }
            if end > first, said <= most { ends += [end] + cents(end, other) }
        }
        // 17.4.1 and 192.168.1.1, and 126.0.6478.127, which has a lone 0 that no phone number has.
        var parts = [at..<first]
        while parts.count < 4, let last = parts.last?.upperBound, has(Self.point, at: last), let next = plainEnd(last + 1) {
            parts.append(last + 1..<next)
            let areBytes = parts.allSatisfy { number($0)! < 256 }
            if areBytes, parts.count == 4 || parts.map(\.count).reduce(0, +) <= 6 { ends.append(next) }
            if parts.count == 4, parts[0].count <= 3, codes[parts[1].lowerBound] == 0x30, parts[2].count <= 4, parts[3].count <= 3 { ends.append(next) }
        }
        return ends
    }
}
