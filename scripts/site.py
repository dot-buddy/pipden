#!/usr/bin/env python3
"""Build pipden's page, https://dot-buddy.github.io/pipden/, in English and Korean.

    python3 scripts/site.py [out_dir]      # default _site

The words are in T below; Pip comes from art/, the pictures from docs/media/. .github/workflows/pages.yml runs this and publishes it.
Colours and the header follow the Dot Buddy home page (scripts/site.py in dot-buddy/dot-buddy). Standard library only.
"""
import html, json, shutil, struct, sys, zlib
from datetime import date
from pathlib import Path

SRC = Path(__file__).resolve().parent.parent
OUT = Path(sys.argv[1] if len(sys.argv) > 1 else SRC / "_site").resolve()
SITE = "https://dot-buddy.github.io/pipden/"
REPO = "https://github.com/dot-buddy/pipden"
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
  title="pipden: a small, fast macOS terminal that brings your tabs back and shows which one needs you", home="https://dot-buddy.github.io/", readme=REPO + "#readme", other="ko/", other_label="한국어", p="",
  h="Twenty tabs open,<br>one of them waiting for you.<br>See which.",
  desc="A small, fast macOS terminal for people who have many things going at once. Quit it or restart the Mac, and your windows and tabs come back. With Claude Code, it also shows which session needs you.",
  copy="Copy", copied="Copied", cmdlabel="Install command",
  need=f'Free and open source, for Apple silicon Macs with macOS 15 or later. It goes into <code>~/Applications</code> after its signature is checked, and never asks for a password. <a href="{REPO}/blob/main/install.sh">Read the script</a>',
  demo="A session in another workspace asks something and Pip shows it; ⌘2 goes there; after quitting and opening pipden again, the tabs and conversations are back",
  pip_h="Pip tells you first",
  pip_p="Pip lives at the bottom of the sidebar. Hence the name: pipden, Pip's den. Pip keeps an eye on every Claude Code session, and there is nothing to set up: pipden reads the state Claude Code itself keeps.",
  st=[("ask","1 ask","2 running","Someone is waiting. Click the notification and you are in that tab."),("running","3 running","","Everyone is busy. Get on with your own work."),("idle","all idle","","All done. Nothing needs you.")],
  f_h="What it does well",
  f=[("Your place is kept","Quit, crash, reboot: windows, workspaces, tabs and their folders come back. Closed one by mistake? <kbd>⌘⇧T</kbd>"),
     ("Conversations continue","After a restart, or when you reopen a closed tab, Claude picks up the same conversation."),
     ("Everything in reach","Workspaces on the left, tabs at the top. Hold <kbd>⌘</kbd> or <kbd>⌃</kbd> to see their numbers, press one to go there."),
     ("Fast and quiet","Ghostty's engine, drawn on the GPU, in a native Swift app. No account and no statistics.")],
  more_h="Read on", more=[("Shortcuts","#keys"),("Settings","#settings"),("Scripting with the pipden command","#the-command"),("Good to know before you switch","#good-to-know"),("Uninstall","#uninstall")],
  bud_h="Dot Buddy drops by", bud_p="Dot Buddy is the pet that walks on your windows and tells you when an agent is done. If you use both, it sometimes visits Pip in the sidebar.", bud_a="Meet Dot Buddy",
  foot="pipden is an independent project. It is not made or endorsed by Anthropic or the Ghostty project.", lic="MIT License", issues="Report a problem"),
"ko": dict(
  title="pipden: 탭을 그대로 돌려주고 나를 기다리는 탭을 알려 주는 작고 빠른 macOS 터미널", home="https://dot-buddy.github.io/ko/", readme=REPO + "/blob/main/README.ko.md", other="../", other_label="English", p="../",
  h="탭은 스무 개,<br>나를 기다리는 탭은 하나.<br>한눈에 찾아요.",
  desc="한꺼번에 여러 일을 벌여 두는 사람을 위한 작고 빠른 macOS 터미널이에요. 앱을 끄거나 맥을 재부팅해도 창과 탭이 그대로 돌아와요. Claude Code를 쓰면 어느 세션이 나를 기다리는지도 보여 줘요.",
  copy="복사", copied="복사했어요", cmdlabel="설치 명령",
  need=f'무료 오픈소스예요. Apple silicon 맥과 macOS 15 이상이 필요해요. 서명을 확인한 뒤 <code>~/Applications</code>에 넣고, 암호는 묻지 않아요. <a href="{REPO}/blob/main/install.sh">스크립트 보기</a>',
  demo="다른 워크스페이스의 세션이 질문하면 Pip이 알려 주고, ⌘2로 그 탭에 가고, pipden을 껐다 켜면 탭과 대화가 돌아오는 화면",
  pip_h="Pip이 먼저 알려 줘요",
  pip_p="사이드바 아래에는 Pip이 살아요. 그래서 이름이 pipden, Pip의 굴이에요. Pip은 Claude Code 세션을 모두 지켜봐요. Claude Code가 스스로 남기는 상태를 읽으니 따로 설정할 게 없어요.",
  st=[("ask","1 ask","2 running","누가 기다려요. 알림을 누르면 그 탭으로 가요."),("running","3 running","","모두 일하는 중이에요. 내 일을 하면 돼요."),("idle","all idle","","다 끝났어요. 기다리는 세션이 없어요.")],
  f_h="이런 걸 잘해요",
  f=[("하던 자리가 남아요","끄거나, 갑자기 꺼지거나, 재부팅해도 창, 워크스페이스, 탭, 폴더가 돌아와요. 실수로 닫았으면 <kbd>⌘⇧T</kbd>를 눌러요."),
     ("대화가 이어져요","다시 켜거나 닫은 탭을 되살리면 Claude가 같은 대화를 이어 가요."),
     ("바로 찾아가요","왼쪽에 워크스페이스, 위에 탭이 있어요. <kbd>⌘</kbd>나 <kbd>⌃</kbd>를 누르고 있으면 번호가 보이고, 그 번호를 누르면 가요."),
     ("빠르고 조용해요","Ghostty 엔진이 GPU로 그리는 Swift 네이티브 앱이에요. 계정도 통계도 없어요.")],
  more_h="더 알아보기", more=[("단축키","#단축키"),("설정","#설정"),("pipden 명령으로 다루기","#명령"),("옮겨 오기 전에 알아 둘 것","#알아-두기"),("제거","#제거")],
  bud_h="도트 친구가 놀러 와요", bud_p="도트 친구(Dot Buddy)는 창 위를 걸어 다니다가 에이전트가 끝나면 알려 주는 펫이에요. 둘 다 쓰면 가끔 사이드바의 Pip에게 들러요.", bud_a="도트 친구 만나기",
  foot="pipden은 독립 프로젝트예요. Anthropic이나 Ghostty 프로젝트가 만들거나 보증하지 않아요.", lic="MIT License", issues="문제 알리기"),
}

CSS = """
:root{--bg:#fbfaf7;--fg:#1f2328;--muted:#59636e;--line:#d8dee4;--code:#f2f0eb;--link:#0b62d6;--accent:#df5b1a;--side:#efebe3;--run:#1f6b52;--ask:#7a5614}
@media (prefers-color-scheme:dark){:root{--bg:#111316;--fg:#e6e8eb;--muted:#9aa4ae;--line:#30363d;--code:#1b1f24;--link:#6cb0ff;--accent:#f08a50;--side:#0f1823;--run:#58dcb0;--ask:#ffd45c}}
*{box-sizing:border-box}html{-webkit-text-size-adjust:100%}
body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.65 -apple-system,BlinkMacSystemFont,"Apple SD Gothic Neo","Segoe UI","Noto Sans KR",sans-serif}
:lang(ko){word-break:keep-all;overflow-wrap:break-word}
a{color:var(--link)}:focus-visible{outline:2px solid var(--accent);outline-offset:2px;border-radius:4px}
header{position:sticky;top:0;z-index:1;display:flex;align-items:center;gap:16px;padding:10px 16px;background:color-mix(in srgb,var(--bg) 88%,transparent);-webkit-backdrop-filter:blur(8px);backdrop-filter:blur(8px);border-bottom:1px solid var(--line)}
header .name{font-weight:700;color:var(--fg);text-decoration:none;display:flex;align-items:center;gap:8px}header .name img{width:24px;height:24px}
header nav{margin-left:auto;display:flex;gap:16px;font-size:14px}
main{max-width:1032px;margin:0 auto;padding:0 16px 72px}
.word{display:flex;align-items:center;gap:12px;font-size:24px;letter-spacing:-.01em;line-height:1;margin-bottom:24px}.word img{width:56px;height:56px;margin-left:-5px}
h1{font-size:clamp(28px,5.4vw,56px);line-height:1.18;letter-spacing:-.025em;margin:64px 0 20px}
.lede{font-size:19px;line-height:1.6;color:var(--muted);max-width:44em;margin:0 0 28px;text-wrap:pretty}p,.den span{text-wrap:pretty}
.cmd{display:flex;align-items:center;gap:12px;background:var(--code);border:1px solid var(--line);border-radius:10px;padding:8px 8px 8px 16px;max-width:860px}
.cmd code{flex:1;min-width:0;overflow-x:auto;white-space:nowrap;background:none;padding:6px 0;font-size:14px}
button{flex:none;font-family:inherit;font-size:15px;font-weight:600;line-height:1;color:#1f3554;background:#8fd0ff;border:0;border-radius:6px;padding:12px 18px;min-height:44px;cursor:pointer}button:hover{background:#a9dbff}
.need{font-size:14px;color:var(--muted);max-width:860px;margin:12px 0 40px}
code{font:.9em/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);padding:.15em .35em;border-radius:4px}
kbd{font:600 .86em/1 -apple-system,BlinkMacSystemFont,sans-serif;background:var(--code);border:1px solid var(--line);border-bottom-width:2px;border-radius:5px;padding:.18em .42em;white-space:nowrap}
img{max-width:100%;height:auto;display:block}.shot{border-radius:12px;width:100%}
h2{font-size:30px;line-height:1.25;letter-spacing:-.015em;margin:0 0 14px}
section{margin-top:88px}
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
.end{display:grid;grid-template-columns:6fr 5fr;gap:48px}.end p{margin:0 0 12px;color:var(--muted)}.end ul{margin:0;padding:0;list-style:none}.end li{padding:5px 0}
.bud{display:grid;grid-template-columns:72px 1fr;gap:20px}.bud img{width:72px;height:72px;image-rendering:pixelated}
footer{border-top:1px solid var(--line);color:var(--muted);font-size:14px}footer div{max-width:1032px;margin:0 auto;padding:24px 16px 48px;display:flex;flex-wrap:wrap;gap:6px 20px}footer p{margin:0;flex:1 1 100%}
@media (max-width:760px){h1{margin-top:40px}.lede{font-size:17px}.pip,.feat,.end{grid-template-columns:1fr;gap:28px}section{margin-top:64px}h2{font-size:25px}.den{padding:4px 14px}.den li{grid-template-columns:45px 1fr;gap:4px 14px}.den li span{grid-column:2}.s{width:45px;height:45px;background-size:auto 45px}@keyframes two{to{background-position-x:-90px}}.end{gap:56px}}
@media (max-width:420px){.cmd{flex-direction:column;align-items:stretch;padding:8px 12px 12px}}
"""
JS = """const b=document.querySelector('.cmd button'),t=b.textContent;b.onclick=async()=>{const c=document.querySelector('.cmd code');try{await navigator.clipboard.writeText(c.textContent)}catch{const r=document.createRange();r.selectNodeContents(c);const s=getSelection();s.removeAllRanges();s.addRange(r);return}b.textContent=b.dataset.done;setTimeout(()=>b.textContent=t,1600)}"""

def page(lang):
    t = T[lang]; p = t["p"]; url = SITE + ("ko/" if lang == "ko" else ""); e = html.escape
    st = "".join(f'<li class="{k}"><div class="s {k}"></div><div><b>{a}</b>{f"<small>{b}</small>" if b else ""}</div><span>{d}</span></li>' for k, a, b, d in t["st"])
    f = "".join(f"<div><h3>{a}</h3><p>{b}</p></div>" for a, b in t["f"])
    more = "".join(f'<li><a href="{t["readme"].replace("#readme", "")}{b}">{a}</a></li>' for a, b in t["more"])
    return f"""<!doctype html>
<html lang="{lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{e(t['title'])}</title><meta name="description" content="{e(t['desc'])}">
<link rel="canonical" href="{url}"><link rel="alternate" hreflang="en" href="{SITE}"><link rel="alternate" hreflang="ko" href="{SITE}ko/"><link rel="alternate" hreflang="x-default" href="{SITE}">
<link rel="icon" href="{p}media/icon.png">
<meta property="og:type" content="website"><meta property="og:title" content="{e(t['title'])}"><meta property="og:description" content="{e(t['desc'])}"><meta property="og:url" content="{url}"><meta property="og:image" content="{SITE}media/window-light.png"><meta name="twitter:card" content="summary_large_image">
<style>{CSS.replace('PREFIX', p)}</style></head><body>
<header><a class="name" href="./"><img src="{p}media/icon.png" alt="">pipden</a><nav><a href="{t['home']}">Dot Buddy</a><a href="{t['other']}">{t['other_label']}</a><a href="{REPO}">GitHub</a></nav></header>
<main>
<h1><span class="word"><img src="{p}media/icon.png" width="56" height="56" alt="">pipden</span>{t['h']}</h1>
<p class="lede">{t['desc']}</p>
<div class="cmd"><code tabindex="0" aria-label="{t['cmdlabel']}">{CMD}</code><button type="button" data-done="{t['copied']}" aria-live="polite">{t['copy']}</button></div>
<p class="need">{t['need']}</p>
<img class="shot" src="{p}media/demo.gif" width="1000" height="614" alt="{e(t['demo'])}">
<section class="pip"><div><h2>{t['pip_h']}</h2><p>{t['pip_p']}</p></div><ul class="den">{st}</ul></section>
<section><h2>{t['f_h']}</h2><div class="feat">{f}</div></section>
<section class="end"><div class="bud"><img src="https://dot-buddy.github.io/docs/media/icon.png" width="72" height="72" alt=""><div><h2>{t['bud_h']}</h2><p>{t['bud_p']}</p><a href="{t['home']}">{t['bud_a']}</a></div></div>
<div><h2>{t['more_h']}</h2><ul>{more}</ul></div></section>
</main>
<footer><div><p>{t['foot']}</p><a href="{REPO}/blob/main/LICENSE">{t['lic']}</a><a href="{REPO}/issues">{t['issues']}</a><a href="https://github.com/dot-buddy">github.com/dot-buddy</a></div></footer>
<script>{JS}</script></body></html>"""

if OUT.exists(): shutil.rmtree(OUT)
(OUT / "media").mkdir(parents=True); (OUT / "ko").mkdir()
for n in ("ask", "running", "idle"): sheet(n)
for n in ("icon.png", "demo.gif", "window-light.png"): shutil.copy(SRC / "docs/media" / n, OUT / "media" / n)
(OUT / "index.html").write_text(page("en")); (OUT / "ko/index.html").write_text(page("ko"))
today = date.today().isoformat()
(OUT / "sitemap.xml").write_text('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
                                 + "".join(f"  <url><loc>{SITE}{s}</loc><lastmod>{today}</lastmod></url>\n" for s in ("", "ko/")) + "</urlset>\n")
print(f"site: {OUT}")
