// Ported from NSEvent+Extension.swift and Ghostty.Input.swift in Ghostty (MIT). See NOTICE.md.
import AppKit
import Carbon
import GhosttyKit

enum Mods {
    static func toGhostty(_ flags: NSEvent.ModifierFlags) -> ghostty_input_mods_e {
        var m: UInt32 = GHOSTTY_MODS_NONE.rawValue
        if flags.contains(.shift) { m |= GHOSTTY_MODS_SHIFT.rawValue }
        if flags.contains(.control) { m |= GHOSTTY_MODS_CTRL.rawValue }
        if flags.contains(.option) { m |= GHOSTTY_MODS_ALT.rawValue }
        if flags.contains(.command) { m |= GHOSTTY_MODS_SUPER.rawValue }
        if flags.contains(.capsLock) { m |= GHOSTTY_MODS_CAPS.rawValue }
        // Tell the right-hand keys apart: macos-option-as-alt = left depends on it.
        let raw = flags.rawValue
        if raw & UInt(NX_DEVICERSHIFTKEYMASK) != 0 { m |= GHOSTTY_MODS_SHIFT_RIGHT.rawValue }
        if raw & UInt(NX_DEVICERCTLKEYMASK) != 0 { m |= GHOSTTY_MODS_CTRL_RIGHT.rawValue }
        if raw & UInt(NX_DEVICERALTKEYMASK) != 0 { m |= GHOSTTY_MODS_ALT_RIGHT.rawValue }
        if raw & UInt(NX_DEVICERCMDKEYMASK) != 0 { m |= GHOSTTY_MODS_SUPER_RIGHT.rawValue }
        return ghostty_input_mods_e(m)
    }

    static func fromGhostty(_ m: ghostty_input_mods_e) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if m.rawValue & GHOSTTY_MODS_SHIFT.rawValue != 0 { f.insert(.shift) }
        if m.rawValue & GHOSTTY_MODS_CTRL.rawValue != 0 { f.insert(.control) }
        if m.rawValue & GHOSTTY_MODS_ALT.rawValue != 0 { f.insert(.option) }
        if m.rawValue & GHOSTTY_MODS_SUPER.rawValue != 0 { f.insert(.command) }
        return f
    }
}

extension NSEvent {
    func ghosttyKey(_ action: ghostty_input_action_e, translationMods: NSEvent.ModifierFlags? = nil) -> ghostty_input_key_s {
        var k = ghostty_input_key_s()
        k.action = action
        k.keycode = UInt32(keyCode)
        k.mods = Mods.toGhostty(modifierFlags)
        // Assume control and command take no part in translating text (the same guess Ghostty makes).
        k.consumed_mods = Mods.toGhostty((translationMods ?? modifierFlags).subtracting([.control, .command]))
        // Reading characters from flagsChanged throws.
        if type == .keyDown || type == .keyUp,
           let c = characters(byApplyingModifiers: [])?.unicodeScalars.first {
            k.unshifted_codepoint = c.value
        }
        return k
    }

    /// Text to pass to the engine. Control characters go back to the original letter so the engine can make them; function keys such as arrows give nil.
    var ghosttyText: String? {
        guard let characters else { return nil }
        if characters.count == 1, let s = characters.unicodeScalars.first {
            if s.value < 0x20 { return self.characters(byApplyingModifiers: modifierFlags.subtracting(.control)) }
            if (0xF700...0xF8FF).contains(s.value) { return nil }
        }
        return characters
    }
}

enum InputSource {
    /// For testing: pretends this input source is on.
    nonisolated(unsafe) static var fake: String?
    static var id: String? {
        if let fake { return fake }
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }
}
