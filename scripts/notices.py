#!/usr/bin/env python3
"""Writes THIRD_PARTY_NOTICES.txt: the licences of everything inside the app. Run it after changing the engine. Needs vendor/ghostty with its packages (zig-pkg).
Texts that are not in those packages are in licenses/."""
import glob, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ENGINE, OURS = ROOT / "vendor/ghostty", ROOT / "licenses"
hashes = {}
for f in [ENGINE / "build.zig.zon", *ENGINE.glob("pkg/*/build.zig.zon")]:
    for name, body in re.findall(r"\.(\w+) = \.\{((?:[^{}])*?\.url[^{}]*)\}", f.read_text()):
        if h := re.search(r'\.hash = "([^"]+)"', body):
            hashes[name] = h[1]
pkg = lambda name, file: ENGINE / "zig-pkg" / hashes[name] / file

PARTS = [
    ("Ghostty (https://github.com/ghostty-org/ghostty, commit 5123a918e0fcac363bbeeb8fbb906a72eaa7a6d8, with patches/embed-api.patch, patches/link-korean.patch, patches/picture-under-mouse.patch, patches/process-group-reap.patch)", "MIT", [ENGINE / "LICENSE"]),
    ("Dot Buddy characters and icon (https://github.com/dot-buddy/characters)", "CC BY-NC 4.0", [ROOT / "art/LICENSE-dot-buddy.md"]),
    ("GNU libintl, from gettext 0.24 (https://www.gnu.org/software/gettext/). Linked into the app; see \"Relinking\" below", "LGPL-2.1-or-later", [OURS / "LGPL-2.1.txt"]),
    ("Shell integration scripts ghostty/shell-integration/bash/ghostty.bash, zsh/.zshenv and zsh/ghostty-integration, based on kitty (https://github.com/kovidgoyal/kitty). Separate files that the shell reads", "GPL-3.0-or-later", [OURS / "GPL-3.0.txt"]),
    ("bash-preexec (https://github.com/rcaloras/bash-preexec)", "MIT", [OURS / "bash-preexec.txt"]),
    ("z2d 0.13.2 (source: https://github.com/vancluever/z2d)", "MPL-2.0", [OURS / "MPL-2.0.txt"]),
    ("Terminal themes from iTerm2-Color-Schemes (https://github.com/mbadolato/iTerm2-Color-Schemes), each with one palette line added by our build", "MIT", [OURS / "iterm2-color-schemes.txt"]),
    ("JetBrains Mono (https://github.com/JetBrains/JetBrainsMono)", "OFL-1.1", [pkg("jetbrains_mono", "OFL.txt")]),
    ("Symbols Nerd Font (https://github.com/ryanoasis/nerd-fonts)", "MIT", [pkg("nerd_fonts_symbols_only", "LICENSE")]),
    ("FreeType (https://freetype.org). Portions of this software are copyright The FreeType Project. All rights reserved", "FreeType License", [pkg("freetype", "LICENSE.TXT"), pkg("freetype", "docs/FTL.TXT")]),
    ("libpng", "libpng-2.0", [pkg("libpng", "LICENSE")]),
    ("zlib", "Zlib", [pkg("zlib", "LICENSE")]),
    ("Oniguruma", "BSD-2-Clause", [pkg("oniguruma", "COPYING")]),
    ("glslang", "BSD-3-Clause and others", [pkg("glslang", "LICENSE.txt")]),
    ("SPIRV-Cross", "Apache-2.0", [pkg("spirv_cross", "LICENSE")]),
    ("simdutf", "MIT", [OURS / "simdutf.txt"]),
    ("Highway", "Apache-2.0 or BSD-3-Clause", [pkg("highway", "LICENSE-BSD3")]),
    ("Wuffs", "Apache-2.0 or MIT", [pkg("wuffs", "LICENSE-MIT")]),
    ("Dear ImGui", "MIT", [pkg("imgui", "LICENSE.txt")]),
    ("Dear Bindings", "MIT", [OURS / "dear-bindings.txt"]),
    ("libxev", "MIT", [pkg("libxev", "LICENSE")]),
    ("zig-objc", "MIT", [pkg("zig_objc", "LICENSE")]),
    ("uucode", "MIT", [pkg("uucode", "LICENSE.md")]),
    ("libvaxis", "MIT", [pkg("vaxis", "LICENSE")]),
    ("zf", "MIT", [pkg("zf", "LICENSE")]),
]
RULE = "=" * 78
out = ["pipden includes the following software, fonts and data.\n",
       *[f"- {n.split(' (')[0]}: {l}" for n, l, _ in PARTS],
       "\nRelinking: the complete source of pipden, the engine patch and the build steps are at https://github.com/dot-buddy/pipden,",
       "so the app can be rebuilt with a changed libintl (vendor/ghostty/pkg/libintl)."]
missing = [str(f) for _, _, fs in PARTS for f in fs if not f.is_file()]
if missing:
    sys.exit("missing:\n" + "\n".join(missing))
for name, licence, files in PARTS:
    out += ["", RULE, name, f"Licence: {licence}", RULE, ""] + [f.read_text(errors="replace").strip() + "\n" for f in files]
(ROOT / "THIRD_PARTY_NOTICES.txt").write_text("\n".join(out) + "\n")
print(len(PARTS), "parts")
