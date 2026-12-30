<p align="center"><img src="docs/media/icon.png" alt="" width="112"></p>

<h1 align="center">pipden</h1>

<p align="center"><a href="README.md">English</a> | 한국어</p>

**탭은 스무 개, 나를 기다리는 탭은 하나. 한눈에 찾아요.**

pipden은 한꺼번에 여러 일을 벌여 두는 사람을 위한 작고 빠른 macOS 터미널이에요. 앱을 끄거나 맥을 재부팅해도 창과 탭이 그대로 돌아와요. Claude Code나 Codex를 쓰면 어느 세션이 일하는지, 어느 세션이 나를 기다리는지도 보여 주고 대화까지 이어 줘요.

사이드바 아래에는 Pip이 살아요. 누가 기다리면 Pip이 먼저 알려 줘요. 그래서 이름이 pipden, Pip의 굴이에요.

<p align="center"><img src="docs/media/demo.gif" alt="다른 워크스페이스의 세션이 질문하면 Pip이 알려 주고, ⌘2로 그 탭에 가고, pipden을 껐다 켜면 탭과 대화가 돌아오는 화면" width="860"></p>

## 어떤 셸에서든

- **하던 자리가 남아요.** 끄거나, 갑자기 꺼지거나, 재부팅해도 창, 워크스페이스, 탭, 폴더가 돌아와요. 실수로 닫았으면 ⌘⇧T를 눌러요.
- **바로 찾아가요.** 왼쪽에 워크스페이스, 위에 탭이 있고 저마다 번호가 있어요. ⌘나 ⌃를 누르고 있으면 번호가 보여요. 끌어서 순서를 바꾸고, 중요한 건 색으로 표시해요.
- **빨라요.** [Ghostty](https://ghostty.org) 엔진이 GPU로 그려요. 앱은 외부 패키지 없는 Swift 네이티브예요.
- **스크립트로 다뤄요.** 탭 안에서 `pipden new-tab`, `pipden send`, `pipden read-screen` 같은 명령을 쓸 수 있어요.
- **조용해요.** 계정도 통계도 없어요. 네트워크는 업데이트 확인뿐이고, 먼저 물어봐요.

## Claude Code, Codex와 함께

- **누가 나를 기다리는지 보여요.** 워크스페이스와 탭마다 Claude나 Codex가 일하는 중인지, 물어보는 중인지, 쉬는 중인지 나오고, 탭 이름 앞에 그 도구의 로고가 붙어요. 훅이나 설정이 필요 없어요. Claude Code가 남기는 상태와 Codex가 터미널에 알리는 상태를 읽어요.
- **알려 주고 데려다줘요.** 세션이 끝나거나 물어보면 알림이 오고, 누르면 그 탭으로 가요.
- **대화가 이어져요.** 다시 켜거나 닫은 탭을 되살리면 Claude나 Codex가 같은 대화를 이어 가요.
- **사용량이 보여요.** Codex가 5시간·주간 한도를 얼마나 썼는지 사이드바 아래에 나와요. Claude도 상태줄이 넘겨 주면 같이 나와요([docs/integrations.md](docs/integrations.md)).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/window-dark.png">
    <img src="docs/media/window-light.png" alt="pipden 창: 왼쪽에 워크스페이스와 세션 상태, 위에 탭, 가운데에 터미널" width="860">
  </picture>
</p>

## 설치

Apple silicon 맥과 macOS 15 이상이 필요해요.

```bash
curl -fsSL https://raw.githubusercontent.com/dot-buddy/pipden/main/install.sh | bash
```

서명을 확인한 뒤 `~/Applications`에 넣어요([스크립트 내용](install.sh)). 암호는 묻지 않아요.

pipden은 서명은 돼 있지만 Apple 공증은 받지 않았어요. [Releases](https://github.com/dot-buddy/pipden/releases)의 zip을 브라우저로 받으면 macOS가 첫 실행을 막아요. **시스템 설정 > 개인정보 보호 및 보안**에서 **그래도 열기**를 누르면 돼요. 위 명령으로 설치하면 이 과정이 없어요.

처음 켜면 자동으로 업데이트할지 물어봐요. 새 버전은 모든 세션이 쉬고 자리를 비웠을 때나 앱을 끌 때만 설치해요. 바로 바꾸고 싶으면 Pip 위의 **Update available** 말풍선을 누르면 돼요. 새 버전이 켜지지 않으면 이전 버전으로 돌아와요.

### Homebrew

```bash
brew install --cask doldoldol21/tap/pipden
```

Homebrew로 받은 앱은 인터넷에서 온 파일로 표시돼서, 처음 켤 때 위처럼 **그래도 열기**를 눌러야 해요. 첫 번째 명령으로 이미 설치했다면 그 앱을 그대로 Homebrew로 관리할 수 있어요.

```bash
brew install --cask --adopt --appdir=~/Applications doldoldol21/tap/pipden
```

### 권한

macOS는 탭 안의 프로그램을 pipden으로 봐요. 프로그램이 문서 폴더나 마이크를 처음 쓸 때 pipden 이름으로 물어봐요. 폴더마다 묻는 게 번거로우면 시스템 설정 > 개인정보 보호 및 보안에서 pipden에 **전체 디스크 접근 권한**을 주세요. 그러면 pipden에서 실행하는 모든 프로그램도 그 권한을 가져요.

## 단축키

| | |
|---|---|
| ⌘N, ⌘T, ⌘⇧N | 새 워크스페이스, 탭, 창 |
| ⌘1 … ⌃1 … | 워크스페이스로, 탭으로 이동. ⌘나 ⌃를 누르고 있으면 번호가 보이고, 열 번째부터는 두 자리를 이어 눌러요 |
| ⌘⇧U | 안 읽은 탭으로 이동 |
| ⌘D | 옆에 탭 하나 열기. 가운데 선을 끌어 폭을 나눠요 |
| ⌘⇧D | 나눈 화면 풀기. 두 탭은 그대로 남아요 |
| ⌘⌥←, ⌘⌥→ | 나란히 놓인 두 탭 중 왼쪽, 오른쪽으로 |
| ⌘W, ⌘⇧W | 탭 닫기, 워크스페이스 닫기 |
| ⌘⇧T | 마지막에 닫은 것 되살리기 |
| ⌘⇧R | 워크스페이스 이름 바꾸기 |
| ⌘F, ⌘K, ⌘B | 찾기, 화면 지우기, 사이드바 |
| ⌘-클릭 | 링크·파일·그림(Claude Code 썸네일 등)을 해당 앱으로 열기. ⌥도 누르면 Finder에서 보기 |

워크스페이스는 끌어서 순서를 바꾸고, 탭은 워크스페이스에 놓아 옮겨요. 탭을 터미널 왼쪽이나 오른쪽 절반에 놓으면 지금 탭 옆에 나란히 보이고, 탭 막대에서 끌어 떼면 다시 따로 보여요. 워크스페이스를 오른쪽 클릭하면 색을 고를 수 있어요.

## 설정

⌘,에 테마, 사이드바 캐릭터, 탭 아이콘(도구 로고나 Dot Buddy 아이콘), 어떤 사용량을 보일지 같은 켜고 끄는 항목이 있어요. 글꼴과 단축키는 `~/.config/pipden/config.ghostty`에 [Ghostty 형식](https://ghostty.org/docs/config)으로 적어요. **Open Config File…** 메뉴가 파일을 만들고, ⌘⇧,로 다시 읽어요.

훅이나 상태줄이 파일을 써 주면 사용량, 서브에이전트 수, 계정도 보여 줘요: [docs/integrations.md](docs/integrations.md)

## 명령

모든 탭의 `PATH`에 `pipden`이 있어요. 전체 목록은 `pipden help`로 봐요.

```bash
pipden list                                        # 워크스페이스, 탭, 세션 상태
pipden new-workspace --name api --cwd ~/code/api --command claude
pipden send --surface surface:5 'npm test\n'
pipden read-screen --surface surface:5 --lines 20
```

pipden 탭 안에서만 동작해요. 다른 터미널, tmux, 백그라운드 작업에서 쓰려면 설정에서 **Let programs outside pipden control it**을 켜세요. 이유는 [SECURITY.md](SECURITY.md)에 있어요.

## 알아 두기

- pipden을 끄면 Claude나 Codex가 쓰던 답과 셸에서 돌던 프로그램은 끊겨요. 대화는 돌아오지만 프로그램은 돌아오지 않아요. `caffeinate`와 `pmset noidle`만 그 탭에서 다시 실행돼요. `tail -f`나 `npm run dev`처럼 더 넣고 싶으면 `~/.config/pipden/restart`에 명령 앞부분을 한 줄에 하나씩 적어요.
- 화면 나누기는 좌우 두 칸까지예요. 위아래나 세 칸은 없어요.
- 앱 화면은 영어예요. 터미널에서는 한글 입력이 돼요.

## 제거

pipden을 끄고 `~/Applications/pipden.app`을 휴지통에 넣은 다음:

```bash
rm -rf ~/Library/Application\ Support/pipden ~/.config/pipden
rm -f ~/.local/bin/pipden                                  # 링크를 만들었다면
defaults delete io.github.doldoldol21.pipden 2>/dev/null
tccutil reset All io.github.doldoldol21.pipden             # 준 권한을 지워요
```

Claude 대화는 `~/.claude`에, Codex 대화는 `~/.codex`에 그대로 있어요. 어느 터미널에서든 `claude --resume`, `codex resume`으로 이어 갈 수 있어요.

## 도움과 기여

버그와 제안은 [Issues](https://github.com/dot-buddy/pipden/issues)에, 보안 문제는 [여기](SECURITY.md)로 알려 주세요. 직접 빌드하는 방법은 [CONTRIBUTING.md](CONTRIBUTING.md)에 있어요.

pipden은 독립 프로젝트예요. Anthropic, OpenAI, Ghostty 프로젝트가 만들거나 보증하지 않아요. 탭의 Claude·Codex 로고는 각 회사의 상표예요.

코드는 [MIT License](LICENSE)예요. 캐릭터와 아이콘은 [Dot Buddy](https://github.com/dot-buddy/dot-buddy)의 것이고 [CC BY-NC 4.0](art/LICENSE-dot-buddy.md)이라, 팔거나 파는 물건에 쓸 수 없어요. pipden에 들어간 다른 분들의 작업은 [NOTICE.md](NOTICE.md)에 있어요.
