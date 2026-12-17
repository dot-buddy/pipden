import AppKit

/// Key positions and letters (US layout). Lets ⌥ act as Meta while typing Korean, and gives `pipden send-key` its key names.
enum USKeys {
    static let code: [Character: UInt32] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33,
        "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
    ]
    static let character = Dictionary(uniqueKeysWithValues: code.map { ($0.value, $0.key) })
}

extension NSEvent {
    /// The letter this key means in a shortcut: what is printed on it (French ⌘Z is where US has W). Layouts without Latin letters (Korean, Russian…) use the US letter at that position.
    var shortcut: Character? {
        // "Dvorak - QWERTY ⌘" has other letters while ⌘ is down.
        let c = characters(byApplyingModifiers: modifierFlags.intersection(.command))?.lowercased().first
        return c.map { $0.isASCII && !$0.isWhitespace && $0.asciiValue! > 32 } == true ? c : USKeys.character[UInt32(keyCode)]
    }
}
