# macOS 회의록 자동화

다른 Mac에서 이어서 설치·검증하려면 [HANDOFF.md](HANDOFF.md)를 먼저 확인하세요.
공개 이슈·PR에 첨부하면 안 되는 자료와 제보 절차는 [SECURITY.md](SECURITY.md)를
확인하세요.

macOS `음성 메모`의 지정한 논리 폴더에 들어온 새 녹음만 로컬 inbox로 안전하게 복사하고, Finder Folder Action이 Gemini와 Notion 처리를 단발 실행하는 Swift CLI와 상태 확인용 SwiftUI 앱입니다. 수동으로 inbox에 파일을 넣는 기존 흐름도 그대로 지원합니다.

```text
Voice Memos `회의록` 폴더 ── launchd(60초, 단발 collect) ──> inbox/.incoming
                                                     │ 원자적 이동
                                                     ▼
                                                  inbox/*.m4a
                                                     │ Folder Action
                                                     ▼
                                        Gemini 판별/정리 ──> Notion
```

## 개인정보 처리 원칙

- 개발, 프론트엔드, 백엔드, 인프라, 제품·프로젝트 기획, 디자인 관련 업무 내용만 회의록으로 만듭니다.
- 사적이거나 비업무인 녹음은 Notion에 등록하지 않고 로컬 `completed`로 이동합니다.
- 업무와 사담이 섞인 경우 업무 내용만 정리하도록 프롬프트와 Swift 후처리를 적용합니다.
- 비업무 판정 결과의 요약과 목록은 로컬 저장 전에 강제로 제거합니다.
- 사용자 지정 프롬프트를 사용해도 번들된 개인정보 정책이 항상 우선 적용됩니다.
- 업무 여부 판별은 Gemini에서 수행하므로 자동 수집된 새 녹음은 판별을 위해 Gemini API에 업로드됩니다. 업로드 전 사적 녹음을 로컬에서 분류하는 기능은 없습니다.
- Gemini 업로드 파일은 처리 후 삭제를 시도하며, API 키·녹음 내용·회의록 본문·음성 메모 원본 파일명은 로그에 남기지 않습니다.

## 공개 저장소와 로컬 데이터 분리

Git에 포함하는 설정은 placeholder만 있는
`Configuration/config.example.json` 하나입니다. 실제 `config.json`은 기본적으로
`~/Library/Application Support/MeetingMinutes`에 저장하며 저장소 안의 같은 이름 파일도
`.gitignore`로 제외합니다.

다음 로컬 데이터도 Git에서 제외됩니다.

- 회의 녹음과 영상·자막 파일
- Voice Memos 및 SQLite 데이터베이스와 sidecar
- `.incoming`, `.processing`, `completed`, `failed`의 처리 파일
- collector 상태, 작업 JSON, 임시 receipt, 로그
- `.env`, 로컬 설정, 로컬 인수인계 메모

`.gitignore`는 이미 추적 중인 파일을 자동으로 제거하지 않으며 `git add -f`로 우회할 수
있습니다. 녹음이나 API 키를 실수로 커밋했다면 단순히 다음 커밋에서 삭제하는 것으로는
충분하지 않습니다. 키를 먼저 폐기·재발급하고 Git 기록에서도 해당 파일을 제거하세요.

공개 전에는 다음 점검을 실행합니다. Git 추적 파일과 ignore되지 않은 신규 파일에서
보호 대상 확장자·런타임 경로·일반적인 토큰 형식을 검사하며, 감지된 비밀값이나 파일명은
출력하지 않습니다.

```sh
Scripts/audit-public-tree.sh
```

## 요구 사항

- macOS 13 이상
- Swift 5.10 이상
- Gemini API 키
- Notion integration 토큰과 공유된 데이터 소스
- 자동 수집 시 설치된 CLI에 대한 macOS Full Disk Access

Notion 데이터 소스에는 다음 속성이 필요합니다.

| 기본 이름 | 타입 | 용도 |
|---|---|---|
| `Name` | Title | 회의록 제목 |
| `Source Hash` | Rich text | 중복 방지용 SHA-256 |

속성명은 설정 파일에서 변경할 수 있습니다. GUI에서는 추가 속성을 여러 개 구성할 수
있으며 `생성 날짜`(Notion 자동), `회의 날짜`(녹음 수정 시각), `원본 파일명` 값을
지원합니다. 최신 Notion API에서는 페이지 생성에 데이터 소스 ID를 사용하므로
`dataSourceID` 사용을 권장합니다. 데이터베이스 ID만 지정하면 데이터 소스가 하나일 때
자동으로 해석합니다.

일반 Notion 페이지 ID는 `dataSourceID`로 사용할 수 없습니다. 일반 페이지를 회의록
보관 위치로 쓰려면 그 아래에 위 속성을 가진 데이터베이스를 먼저 만들고 실제 데이터
소스 ID를 설정하세요.

## 빌드와 설정

```sh
swift build -c release
```

공개 설정 템플릿을 기본 경로에 복사합니다. 스크립트는 기존 설정을 덮어쓰지 않으며
새 파일 권한을 `600`으로 제한합니다.

```sh
Scripts/init-config.sh
```

생성 위치는 다음과 같습니다.

```text
~/Library/Application Support/MeetingMinutes/config.json
```

다른 위치가 필요하면 경로를 하나 전달할 수 있습니다.

```sh
Scripts/init-config.sh "/private/path/to/config.json"
```

이후 GUI 설정 화면에서 실제 API 키와 Notion 대상을 입력하거나 파일의
`replace-with-...` placeholder를 직접 교체합니다. 실제 설정 파일은 Git에 추가하지
마세요.

환경변수도 지원하며 설정 파일보다 우선합니다.

- `GEMINI_API_KEY`, `GEMINI_MODEL`, `GEMINI_FALLBACK_MODELS`, `GEMINI_PROMPT_PATH`
- `NOTION_API_KEY`, `NOTION_DATA_SOURCE_ID`, `NOTION_DATABASE_ID`
- `MEETING_INBOX_PATH`, `MEETING_STATE_PATH`, `MEETING_LOG_PATH`
- `VOICE_MEMOS_PATH`, `VOICE_MEMOS_METADATA_PATH`, `VOICE_MEMOS_FOLDER_NAME`

`GEMINI_FALLBACK_MODELS`는 쉼표로 구분합니다. 기본값은
`gemini-3.5-flash,gemini-3.5-flash-lite`이며, 기본 모델이 재시도 후에도
HTTP 429를 반환할 때 순서대로 전환합니다. 30분을 초과한 호환 음성은 로컬 임시
파일로 30분씩 나누어 상세 분석한 뒤 전체 주제 흐름을 다시 병합하며, 임시 파일은
처리 직후 삭제합니다.

`VOICE_MEMOS_PATH` 기본값은 다음과 같습니다.

```text
~/Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings
```

음성 메모 앱의 폴더는 Finder 디렉터리가 아니라 앱 내부 메타데이터입니다. `collector.voiceMemosFolderName`을 설정하면 메타데이터 DB를 읽기 전용으로 조회해 그 폴더에 속한 파일만 수집합니다. DB, 원본 파일, 폴더 구성은 수정하지 않습니다. 설정한 폴더가 없거나 현재 macOS의 메타데이터 형식을 안전하게 판별할 수 없으면 전체 녹음으로 대체하지 않고 수집을 실패시킵니다.

음성 메모 앱에서 `회의록` 폴더를 만든 뒤 처리할 녹음만 그 폴더로 이동하고, 설정을 다음처럼 유지하세요.

```json
"collector": {
  "voiceMemosPath": "~/Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings",
  "voiceMemosMetadataPath": "~/Library/Group Containers/group.com.apple.VoiceMemos.shared",
  "voiceMemosFolderName": "회의록"
}
```

`voiceMemosFolderName`을 생략하면 이전 버전과 호환되도록 전체 녹음을 대상으로 합니다. 사적 녹음을 API로 보내지 않으려면 이 값을 반드시 유지하세요.

Folder Action과 launchd는 로그인 셸의 환경변수를 안정적으로 상속하지 않으므로 자동 실행에는 권한이 `600`인 설정 파일을 사용하세요. `collect` 자체는 Gemini/Notion 키를 사용하지 않지만, 뒤이어 Folder Action이 실행할 `process`에는 키와 Notion ID가 필요합니다.

## Folder Action 설치

1. inbox와 처리용 하위 폴더를 만듭니다.

```sh
mkdir -p "/path/to/MeetingRecordings/.incoming" "/path/to/MeetingRecordings/.processing" "/path/to/MeetingRecordings/completed" "/path/to/MeetingRecordings/failed"
```

2. LaunchAgent 설치 후 실행 파일의 권장 경로는 다음과 같습니다.

```text
/Users/<사용자>/Library/Application Support/MeetingMinutes/bin/meeting-minutes
```

제공된 AppleScript는 이 실행 파일과 기본 `config.json` 경로를 자동으로 사용합니다. 다른 경로를 쓸 때만 `Scripts/folder-action.applescript`의 `executablePath`, `configPath`를 절대 경로로 지정하세요.

3. AppleScript를 컴파일합니다.

```sh
mkdir -p "$HOME/Library/Scripts/Folder Action Scripts"
osacompile -o "$HOME/Library/Scripts/Folder Action Scripts/meeting-minutes.scpt" Scripts/folder-action.applescript
```

4. `Folder Actions Setup`에서 설정의 `paths.inbox` 폴더에 `meeting-minutes.scpt`를 연결합니다.

Folder Action은 inbox 바로 아래로 원자 이동된 완성 파일만 전달합니다. `.incoming`은 복사 중 파일을 숨기는 내부 폴더이며 직접 감시하거나 수동으로 수정하지 마세요.

## Voice Memos 자동 수집 설치

LaunchAgent 설치 스크립트는 실행 파일을 안정적인 경로에 복사하고, 로그인 사용자 영역에서 `collect`를 60초마다 단발 실행합니다. `KeepAlive`를 사용하지 않으므로 상주 프로세스가 아닙니다.

```sh
Scripts/install-launch-agent.sh \
  .build/release/meeting-minutes \
  "$HOME/Library/Application Support/MeetingMinutes/config.json"
```

이후 시스템 설정 → 개인정보 보호 및 보안 → 전체 디스크 접근 권한에서 다음 설치 파일을 추가하고 활성화합니다.

```text
~/Library/Application Support/MeetingMinutes/bin/meeting-minutes
```

Voice Memos 저장소는 macOS 개인정보 보호 대상이므로 이 권한 없이는 수집할 수 없습니다. 권한 부여 후 즉시 다시 실행하려면 다음 명령을 사용합니다.

```sh
launchctl kickstart -k "gui/$UID/com.local.meeting-minutes.voice-memo-collector"
```

첫 번째로 성공한 `collect` 실행은 저장소에 이미 있던 모든 `.m4a`를 기준선으로만 기록하며 복사하지 않습니다. 그 이후 발견된 파일은 다음 조건을 모두 만족할 때 한 번만 가져옵니다.

- 두 번의 연속 실행에서 크기와 수정 시간이 동일하고 크기가 0보다 큼
- `lsof` 기준으로 어떤 프로세스에서도 열려 있지 않음
- AVFoundation이 오디오 트랙과 실제 첫 샘플을 읽을 수 있음

복사는 `inbox/.incoming/<식별자>.partial`에서 완료한 뒤 같은 볼륨의 inbox로 원자 이동합니다. 공개 직전에는 작은 `.receipt` 복구 표식을 원자 저장하고 수집 상태 확정 후 제거합니다. 복사 전후 원본 상태를 다시 확인하며 Voice Memos 원본은 이동·수정·삭제하지 않습니다. 절전 복귀, 재시작, 중복 실행, 원자 이동 직후 강제 종료가 발생해도 수집 상태와 복구 표식을 대조해 중복 복사를 막습니다. 전체 녹음을 반복 해싱하지 않으며, 중단 복구로 목적 파일이 이미 있을 때 해당 신규 후보만 비교합니다.

상태 확인과 삭제:

```sh
launchctl print "gui/$UID/com.local.meeting-minutes.voice-memo-collector"
Scripts/uninstall-launch-agent.sh
```

삭제 스크립트는 LaunchAgent와 설치된 CLI 복사본만 제거합니다. 설정, 수집/처리 이력, 로그, inbox 파일은 보존합니다.

Voice Memos 폴더 형식이 지원되지 않는다는 오류가 표시되면 다음 진단을 실행하세요. 이 명령은 녹음, 제목, 폴더 이름 같은 행 데이터는 출력하지 않고 DB의 테이블·컬럼 구조만 출력합니다.

```sh
"$HOME/Library/Application Support/MeetingMinutes/bin/meeting-minutes" \
  diagnose-voice-memos --schema-only > /tmp/voice-memos-schema.json
```

## GUI 설치와 사용

GUI는 상주 감시를 하지 않습니다. 앱이 열려 있는 동안 설치된 CLI의 로컬 상태 JSON을 2초마다 읽어 진행 단계와 과거 성공·생략·실패 기록을 표시합니다. 실패한 Notion 등록은 선택 후 다시 시도할 수 있으며, 저장된 Gemini 결과를 재사용합니다.

도구막대의 `설정`에서 다음 값을 GUI로 관리할 수 있습니다.

- Gemini API 키
- Notion Integration 토큰
- Notion 데이터 소스 ID 또는 데이터베이스 ID
- Notion 제목(Title) 속성 이름
- Notion 중복 방지(Rich text) 속성 이름
- 여러 개의 추가 속성: 생성 날짜, 회의 날짜, 원본 파일명
- 수동 녹음 폴더

`저장 및 적용`을 누르면 Notion 대상의 현재 스키마를 먼저 확인합니다. 기존의 유일한
Title 속성 이름을 설정값에 맞추고, 중복 방지 및 설정한 추가 속성이 없으면 한 번에
추가합니다. 생성 날짜는 Notion이 자동으로 채우고, 회의 날짜와 원본 파일명은 새
회의록 페이지를 만들 때 입력합니다. 같은 이름의 다른 타입 속성이 이미 있으면 데이터
보호를 위해 타입을 자동 변환하거나 삭제하지 않고 저장을 중단합니다. 데이터베이스 ID를
선택한 경우 데이터 소스가 정확히 하나일 때만 적용됩니다.

저장된 API 키는 설정 화면에 다시 불러오지 않고 `저장됨` 상태만 표시합니다. 보안 입력칸을
비워두면 기존 키를 유지하며 새 값을 입력한 경우에만 교체합니다. 설정은 기존과 동일하게
권한 `600`인 `config.json`에 저장되고, 알 수 없는 기존 설정값도 보존합니다.

녹음 폴더를 바꾸면 `.incoming`, `.processing`, `completed`, `failed`를 만들고 새 폴더에
`meeting-minutes.scpt`를 연결한 다음 기존 폴더의 이 스크립트 연결만 해제합니다. 최초
저장 시 macOS가 `System Events` 자동화 권한을 요청하면 허용하세요. 권한을 거부해도
설정 파일은 저장되지만 Folder Action은 수동으로 연결해야 합니다. 기존 완료 파일과
작업 이력은 새 폴더로 자동 이동하지 않습니다.

릴리스 빌드 후 앱 번들을 설치합니다. 먼저 위 LaunchAgent 설치로 CLI가 권장 경로에 설치되어 있어야 합니다.

```sh
Scripts/install-gui-app.sh .build/release/meeting-minutes-gui
open "$HOME/Applications/Meeting Minutes.app"
```

GUI 삭제는 앱만 휴지통으로 이동하며 CLI와 이력을 보존합니다.

```sh
Scripts/uninstall-gui-app.sh
```

## 수동 실행과 재시도

```sh
.build/release/meeting-minutes collect --config "/path/to/config.json"
.build/release/meeting-minutes status --json --config "/path/to/config.json"
.build/release/meeting-minutes process --config "/path/to/config.json" "/path/to/inbox/recording.m4a"
.build/release/meeting-minutes retry --config "/path/to/config.json" --hash <sha256>
.build/release/meeting-minutes retry --config "/path/to/config.json" --failed
```

수동으로 inbox에 넣은 파일 처리 방식은 변경되지 않았습니다. Gemini 결과가 저장된 뒤 Notion만 실패한 작업은 `retry` 시 Gemini를 다시 호출하지 않습니다. Notion 생성 응답이 유실된 경우에도 `Source Hash`를 먼저 조회한 뒤 생성 여부를 결정합니다.

Voice Memos 저장소 권한 대신 사용자가 접근 가능한 inbox만 사용할 때는 자동 수집기를
끄고 Folder Action만 유지할 수 있습니다.

```sh
launchctl disable "gui/$UID/com.local.meeting-minutes.voice-memo-collector"
launchctl bootout "gui/$UID" \
  "$HOME/Library/LaunchAgents/com.local.meeting-minutes.voice-memo-collector.plist"
```

이 상태에서는 지원하는 녹음 파일을 설정의 `paths.inbox` 바로 아래에 내보내거나
복사하면 됩니다. `.incoming`은 내부 복사 경로이므로 직접 사용하지 마세요.
`install-launch-agent.sh`로 CLI를 다시 설치하면 수집기가 활성화되므로 수동 모드를
유지하려면 설치 직후 위 명령을 다시 실행합니다.

## 런타임 파일과 오류 확인

```text
MeetingRecordings/
├── .incoming/
├── .processing/
├── completed/
└── failed/

~/Library/Application Support/MeetingMinutes/
├── collector/state.json
├── collector.lock
└── jobs/<sha256>/
    ├── job.json
    └── minutes.json

~/Library/Logs/MeetingMinutes/
├── meeting-minutes.log
└── collector-launchd.log
```

저장소 경로, Full Disk Access, inbox 쓰기 권한, 상태 저장 오류는 로컬 로그와 macOS 알림으로 표시됩니다. `minutes.json`은 Notion 재시도에 필요한 동안만 보관하고 완료 또는 비업무 생략 후 삭제합니다.

## 테스트

```sh
swift test
```

테스트는 기존 개인정보·회의록·파일 처리 동작과 함께 전체 기존 녹음 기준선, 폴더 범위 필터, SQL 바인딩, 실행 간 안정성 관측, 열린 파일 대기, 중복 수집 방지, 원본 불변, `.incoming` 원자 이동, GUI 상태 모델, 키 비노출 설정 로드, 기존 JSON 보존, 권한 `600` 저장, 새 inbox 준비, Notion Title 이름 변경, 복수 추가 속성 생성·값 매핑, 잘못된 타입 보호를 검증합니다. 실제 Voice Memos 저장소, Gemini, Notion API는 사용하지 않습니다.
