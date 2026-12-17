# Where the code and art come from

- The code of pipden is under the [MIT License](LICENSE).
- `art/` (Pip and the app icon) is from [Dot Buddy](https://github.com/dot-buddy/characters), CC BY-NC 4.0: [art/LICENSE-dot-buddy.md](art/LICENSE-dot-buddy.md). `Sources/pipden/UI/Tokens.swift` is from the same repository under the MIT License.
- Key, Korean composition and mouse handling in `Sources/pipden/Engine` are condensed from `SurfaceView_AppKit.swift`, `NSEvent+Extension.swift` and `Ghostty.Input.swift` in [Ghostty](https://github.com/ghostty-org/ghostty) (MIT, Copyright (c) 2024 Mitchell Hashimoto, Ghostty contributors).
- The engine is the cmux team's fork of Ghostty (https://github.com/manaflow-ai/ghostty, MIT) with `patches/link-korean.patch`.
- Everything inside the built app, with full licence texts: [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt) (written by `scripts/notices.py`).
