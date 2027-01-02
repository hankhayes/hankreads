import Foundation

/// Recognising an ISBN, scanned or typed. Always handed back as an ISBN-13.
///
/// Foundation only, so the harness can check it without a camera.
enum ISBN {
    /// The ISBN-13 a scanned barcode carries, or nil if it isn't a book's.
    ///
    /// A book's barcode *is* its ISBN-13, printed as an EAN-13 starting 978 or
    /// 979. Everything else gets a nil:
    ///
    /// - **UPC-A**, which the camera reports as an EAN-13 with a leading zero.
    ///   Older mass-market paperbacks carry a shop UPC on the back cover and the
    ///   ISBN barcode inside the front one, so this is a real thing to point at.
    /// - **979-0**, which is sheet music (ISMN), not books.
    /// - A failed check digit, meaning a misread.
    static func fromBarcode(_ payload: String) -> String? {
        let digits = payload.compactMap { $0.isASCII ? $0.wholeNumberValue : nil }
        guard digits.count == 13, payload.unicodeScalars.count == 13 else { return nil }
        guard payload.hasPrefix("978")
                || (payload.hasPrefix("979") && !payload.hasPrefix("9790"))
        else { return nil }

        return weightedSum(digits).isMultiple(of: 10) ? payload : nil
    }

    /// The ISBN-13 for a typed ISBN of either length, hyphens and spaces
    /// allowed, or nil if the text isn't one and should be searched as words.
    ///
    /// The check digit has to be right, so a mistyped ISBN goes to the ordinary
    /// search instead.
    static func fromTyped(_ text: String) -> String? {
        let compact = String(text.filter { !$0.isWhitespace && !"-\u{2010}\u{2011}\u{2012}\u{2013}".contains($0) })
        return fromBarcode(compact) ?? fromISBN10(compact)
    }

    /// An ISBN-10 is the same nine digits as its 978 ISBN-13 with a different
    /// check digit, which can be X, meaning ten.
    private static func fromISBN10(_ text: String) -> String? {
        let characters = Array(text)
        guard characters.count == 10 else { return nil }
        let body = characters.prefix(9).compactMap { $0.isASCII ? $0.wholeNumberValue : nil }
        let last = characters[9]
        guard body.count == 9,
              let check = "xX".contains(last) ? 10 : (last.isASCII ? last.wholeNumberValue : nil)
        else { return nil }

        let sum = body.enumerated().reduce(check) { $0 + $1.element * (10 - $1.offset) }
        guard sum.isMultiple(of: 11) else { return nil }

        let digits = [9, 7, 8] + body
        let newCheck = (10 - weightedSum(digits) % 10) % 10
        return (digits + [newCheck]).map(String.init).joined()
    }

    private static func weightedSum(_ digits: [Int]) -> Int {
        digits.enumerated().reduce(0) { total, digit in
            total + digit.element * (digit.offset.isMultiple(of: 2) ? 1 : 3)
        }
    }
}
