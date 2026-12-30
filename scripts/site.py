#!/usr/bin/env python3
"""Build pipden's page, https://dot-buddy.github.io/pipden/, in English and Korean.

    python3 scripts/site.py [out_dir]      # default _site

The words of the front page are in T below; Pip comes from art/, the pictures from docs/media/. The guide is README.md from its
Install section on, and "What's new" is CHANGELOG.md, both through GitHub's Markdown API. .github/workflows/pages.yml runs this and publishes it.
The top bar, the opening, the closing band, the footer and the base styles are shared with the other Dot Buddy sites: design/site/shell.py
in dot-buddy/characters, checked out into .characters by the workflow. CHARACTERS_SRC points elsewhere, e.g. at a local checkout.
Standard library only.
"""
import json, os, shutil, struct, sys, zlib
from datetime import date
from pathlib import Path

SRC = Path(__file__).resolve().parent.parent
OUT = Path(sys.argv[1] if len(sys.argv) > 1 else SRC / "_site").resolve()
SITE = "https://dot-buddy.github.io/pipden/"
REPO = "https://github.com/dot-buddy/pipden"
CHARACTERS = Path(os.environ.get("CHARACTERS_SRC") or SRC / ".characters")
if not (CHARACTERS / "design/site/shell.py").exists():
    sys.exit(f"{CHARACTERS}/design/site/shell.py not found: check out dot-buddy/characters into .characters, or set CHARACTERS_SRC")
sys.path.insert(0, str(CHARACTERS / "design/site"))
import doc, shell  # noqa: E402
CMD = "curl -fsSL https://raw.githubusercontent.com/dot-buddy/pipden/main/install.sh | bash"

def sheet(name):
    """art/pip-<name>.json -> a strip of frames, one pixel a dot (PNG, standard library only)."""
    d = json.loads((SRC / f"art/pip-{name}.json").read_text()); n = d["size"]
    pal = {k: bytes.fromhex(v[1:]) + b"\xff" for k, v in d["palette"].items()}
    raw = b"".join(b"\0" + b"".join(pal.get(c, b"\0\0\0\0") for f in d["frames"] for c in f[y]) for y in range(n))
    w = n * len(d["frames"])
    chunk = lambda t, b: struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b))
    (OUT / f"media/pip-{name}.png").write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, n, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))

T = {
"en": dict(
  title="pipden: a small, fast macOS terminal that brings your tabs back and shows which one needs you", p="",
  h="Twenty tabs open,<br>one of them waiting for you.<br>See which.",
  desc="A small, fast macOS terminal for people who have many things going at once. Quit it or restart the Mac, and your windows and tabs come back. With Claude Code or Codex, it also shows which session needs you.",
  need=f'Free and open source, for Apple silicon Macs with macOS 15 or later. It goes into <code>~/Applications</code> after its signature is checked, and never asks for a password. <a href="{REPO}/blob/main/install.sh">Read the script</a>',
  demo="A session in another workspace asks something and Pip shows it; ⌘2 goes there; after quitting and opening pipden again, the tabs and conversations are back",
  pip_h="Pip tells you first",
  pip_p="Pip lives at the bottom of the sidebar. Hence the name: pipden, Pip's den. Pip keeps an eye on every Claude Code and Codex session, and there is nothing to set up: pipden reads the state they keep and report.",
  st=[("ask","1 ask","2 running","Someone is waiting. Click the notification and you are in that tab."),("running","3 running","","Everyone is busy. Get on with your own work."),("idle","all idle","","All done. Nothing needs you.")],
  f_h="What it does well",
  f=[("Your place is kept","Quit, crash, reboot: windows, workspaces, tabs and their folders come back. Closed one by mistake? <kbd>⌘⇧T</kbd>"),
     ("Conversations continue","After a restart, or when you reopen a closed tab, Claude picks up the same conversation."),
     ("Everything in reach","Workspaces on the left, tabs at the top. Hold <kbd>⌘</kbd> or <kbd>⌃</kbd> to see their numbers, press one to go there."),
     ("Fast and quiet","Ghostty's engine, drawn on the GPU, in a native Swift app. No account and no statistics.")],
  more_h="Read on", more=[("Shortcuts","#keys"),("Settings","#settings"),("Scripting with the pipden command","#the-command"),("Good to know before you switch","#good-to-know"),("Uninstall","#uninstall")],
  foot="pipden is an independent project. It is not made or endorsed by Anthropic or the Ghostty project.", lic="MIT License",
  readme="README.md", start="## Install", g_h="pipden guide", g_d="Install pipden, learn its keys, change its settings, drive it from scripts, and take it off again.",
  c_h="What's new in pipden", c_d="What changed in each version of pipden, newest first.", c_note="", from_="This page is built from {} automatically."),
"ko": dict(
  title="pipden: 탭을 그대로 돌려주고 나를 기다리는 탭을 알려 주는 작고 빠른 macOS 터미널", p="../",
  h="탭은 스무 개,<br>나를 기다리는 탭은 하나.<br>한눈에 찾아요.",
  desc="한꺼번에 여러 일을 벌여 두는 사람을 위한 작고 빠른 macOS 터미널이에요. 앱을 끄거나 맥을 재부팅해도 창과 탭이 그대로 돌아와요. Claude Code나 Codex를 쓰면 어느 세션이 나를 기다리는지도 보여 줘요.",
  need=f'무료 오픈소스예요. Apple silicon 맥과 macOS 15 이상이 필요해요. 서명을 확인한 뒤 <code>~/Applications</code>에 넣고, 암호는 묻지 않아요. <a href="{REPO}/blob/main/install.sh">스크립트 보기</a>',
  demo="다른 워크스페이스의 세션이 질문하면 Pip이 알려 주고, ⌘2로 그 탭에 가고, pipden을 껐다 켜면 탭과 대화가 돌아오는 화면",
  pip_h="Pip이 먼저 알려 줘요",
  pip_p="사이드바 아래에는 Pip이 살아요. 그래서 이름이 pipden, Pip의 굴이에요. Pip은 Claude Code와 Codex 세션을 모두 지켜봐요. 두 도구가 남기고 알리는 상태를 읽으니 따로 설정할 게 없어요.",
  st=[("ask","1 ask","2 running","누가 기다려요. 알림을 누르면 그 탭으로 가요."),("running","3 running","","모두 일하는 중이에요. 내 일을 하면 돼요."),("idle","all idle","","다 끝났어요. 기다리는 세션이 없어요.")],
  f_h="이런 걸 잘해요",
  f=[("하던 자리가 남아요","끄거나, 갑자기 꺼지거나, 재부팅해도 창, 워크스페이스, 탭, 폴더가 돌아와요. 실수로 닫았으면 <kbd>⌘⇧T</kbd>를 눌러요."),
     ("대화가 이어져요","다시 켜거나 닫은 탭을 되살리면 Claude가 같은 대화를 이어 가요."),
     ("바로 찾아가요","왼쪽에 워크스페이스, 위에 탭이 있어요. <kbd>⌘</kbd>나 <kbd>⌃</kbd>를 누르고 있으면 번호가 보이고, 그 번호를 누르면 가요."),
     ("빠르고 조용해요","Ghostty 엔진이 GPU로 그리는 Swift 네이티브 앱이에요. 계정도 통계도 없어요.")],
  more_h="더 알아보기", more=[("단축키","#단축키"),("설정","#설정"),("pipden 명령으로 다루기","#명령"),("옮겨 오기 전에 알아 둘 것","#알아-두기"),("제거","#제거")],
  foot="pipden은 독립 프로젝트예요. Anthropic이나 Ghostty 프로젝트가 만들거나 보증하지 않아요.", lic="MIT License",
  readme="README.ko.md", start="## 설치", g_h="pipden 사용법", g_d="설치, 단축키, 설정, 명령으로 다루기, 제거까지 한곳에 모았어요.",
  c_h="pipden 바뀐 점", c_d="버전마다 바뀐 점이에요. 새 버전이 위에 있어요.", c_note="내용은 영어로만 적고 있어요.", from_="이 페이지는 {}에서 자동으로 만들어져요."),
}

CSS = """
:root{--side:#efebe3;--run:#1f6b52;--ask:#7a5614}
@media (prefers-color-scheme:dark){:root{--side:#0f1621;--run:#58dcb0;--ask:#ffd45c}}
p,.den span{text-wrap:pretty}
kbd{font:600 .86em/1 -apple-system,BlinkMacSystemFont,sans-serif;background:var(--code);border:1px solid var(--line);border-bottom-width:2px;border-radius:5px;padding:.18em .42em;white-space:nowrap}
main section+section{margin-top:88px}
.pip{display:grid;grid-template-columns:5fr 6fr;gap:48px;align-items:center}.pip p{margin:0;color:var(--muted)}
.den{list-style:none;margin:0;padding:8px 20px;background:var(--side);border-radius:12px}
.den li{display:grid;grid-template-columns:60px 96px 1fr;gap:14px;align-items:center;padding:14px 0}.den li+li{border-top:1px solid color-mix(in srgb,var(--line) 70%,transparent)}
.s{width:60px;height:60px;background-repeat:no-repeat;background-size:auto 60px;image-rendering:pixelated}
.s.ask{background-image:url(PREFIXmedia/pip-ask.png)}.s.idle{background-image:url(PREFIXmedia/pip-idle.png)}
.s.running{background-image:url(PREFIXmedia/pip-running.png);animation:two .667s steps(2) infinite}
@keyframes two{to{background-position-x:-120px}}
@media (prefers-reduced-motion:reduce){.s.running{animation:none}}
.den b{display:block;line-height:1.3}.den small{display:block;font-size:12.5px;line-height:1.3;color:var(--muted)}.den span{font-size:15px;line-height:1.5}
.ask b{color:var(--ask)}.running b{color:var(--run)}.idle b{color:var(--muted)}
.feat{display:grid;grid-template-columns:1fr 1fr;gap:28px 48px;margin:28px 0 0}.feat h3{font-size:18px;margin:0 0 4px}.feat p{margin:0;color:var(--muted)}
.read{list-style:none;margin:0;padding:0;display:flex;flex-wrap:wrap;gap:8px 28px}
@media (max-width:760px){.pip,.feat{grid-template-columns:1fr;gap:28px}main section+section{margin-top:64px}.den{padding:4px 14px}.den li{grid-template-columns:45px 1fr;gap:4px 14px}.den li span{grid-column:2}.s{width:45px;height:45px;background-size:auto 45px}@keyframes two{to{background-position-x:-90px}}}
"""

def page(lang):
    t = T[lang]; p = t["p"]; paths = shell.APPS["pipden"][:2]
    st = "".join(f'<li class="{k}"><div class="s {k}"></div><div><b>{a}</b>{f"<small>{b}</small>" if b else ""}</div><span>{d}</span></li>' for k, a, b, d in t["st"])
    f = "".join(f"<div><h3>{a}</h3><p>{b}</p></div>" for a, b in t["f"])
    more = "".join(f'<li><a href="{shell.PAGES["guide"][lang == "ko"]}{b}">{a}</a></li>' for a, b in t["more"])
    note = f'{t["foot"]} <a href="{REPO}/blob/main/LICENSE">{t["lic"]}</a>'
    alt = t["demo"].replace('"', "&quot;")
    return f"""<!doctype html>
<html lang="{lang}"><head>
{shell.head(lang, t["title"], t["desc"], paths, SITE + "media/window-light.png", CSS.replace("PREFIX", p), app="pipden")}
</head><body>
{shell.header(lang, "pipden", paths, REPO, app="pipden")}
<main>
{shell.hero(lang, "pipden", t["h"], CMD, t["need"], f'src="{p}media/demo.gif" width="1000" height="614" alt="{alt}"', t["desc"])}
<section class="pip"><div><h2>{t['pip_h']}</h2><p>{t['pip_p']}</p></div><ul class="den">{st}</ul></section>
<section><h2>{t['f_h']}</h2><div class="feat">{f}</div></section>
<section><h2>{t['more_h']}</h2><ul class="read">{more}</ul></section>
</main>
{shell.closing(lang)}
{shell.footer(lang, "dot-buddy/pipden", note)}
</body></html>"""

def text_page(lang, here, title, desc, src, body, contents=True):
    """A page of text inside the shell: the guide, what's new."""
    t = T[lang]; paths = shell.PAGES[here][:2]
    note = t["from_"].format(f'<a href="{REPO}/blob/main/{src}">{src}</a>') + f' {t["foot"]}'
    out = OUT / paths[lang == "ko"].removeprefix("/pipden/"); out.mkdir(parents=True)
    (out / "index.html").write_text(f"""<!doctype html>
<html lang="{lang}"><head>
{shell.head(lang, title, desc, paths, SITE + "media/window-light.png", doc.CSS, app="pipden")}
</head><body>
{shell.header(lang, here, paths, REPO, app="pipden")}
<main>
<h1>{title}</h1>
<p class="lede">{desc}</p>
{doc.article(body, lang, contents)}
</main>
{shell.closing(lang)}
{shell.footer(lang, "dot-buddy/pipden", note)}
</body></html>""")

def texts():
    name = "dot-buddy/pipden"
    log = (SRC / "CHANGELOG.md").read_text(); log = doc.body(log[log.index("\n## "):], name, "CHANGELOG.md", "/pipden/media/", {})
    for lang, t in T.items():
        i = lang == "ko"; md = (SRC / t["readme"]).read_text(); at = md.find("\n" + t["start"] + "\n")
        if at < 0: sys.exit(f'{t["readme"]}: the guide starts at "{t["start"]}", which is not there')
        body = doc.body(md[at:], name, t["readme"], "/pipden/media/", {"README.md": shell.PAGES["guide"][0], "README.ko.md": shell.PAGES["guide"][1], "CHANGELOG.md": shell.PAGES["changes"][i]})
        text_page(lang, "guide", t["g_h"], t["g_d"], t["readme"], body)
        text_page(lang, "changes", t["c_h"], " ".join(filter(None, (t["c_d"], t["c_note"]))), "CHANGELOG.md", f'<div lang="en">{log}</div>', contents=False)

if OUT.exists(): shutil.rmtree(OUT)
(OUT / "media").mkdir(parents=True); (OUT / "ko").mkdir()
for n in ("ask", "running", "idle"): sheet(n)
for n in ("icon.png", "demo.gif", "window-light.png"): shutil.copy(SRC / "docs/media" / n, OUT / "media" / n)
(OUT / "index.html").write_text(page("en")); (OUT / "ko/index.html").write_text(page("ko")); texts()
today = date.today().isoformat()
(OUT / "sitemap.xml").write_text('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
                                 + "".join(f"  <url><loc>{SITE}{s}</loc><lastmod>{today}</lastmod></url>\n" for s in ("", "ko/", "guide/", "ko/guide/", "changes/", "ko/changes/")) + "</urlset>\n")
print(f"site: {OUT}")
