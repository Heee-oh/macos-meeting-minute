# 다른 Mac 작업 인수인계

이 문서는 다른 Mac에서 개발과 실제 회의 녹음 자동화를 이어가기 위한 체크리스트입니다. 먼저 전체 설명은 [README.md](README.md)를 읽으세요.

## 현재 상태

- Swift CLI와 SwiftUI GUI 구현 완료
- `launchd` 60초 단발 수집 구현 완료
- Voice Memos 원본은 변경하지 않고 inbox로 복사
- `회의록` 논리 폴더에 속한 녹음만 읽는 메타데이터 필터 구현
- 최초 실행 시 전체 기존 `.m4a`를 기준선으로 기록하고 처리하지 않음
- Gemini 결과 저장 후 Notion만 재시도하는 복구 흐름 구현
- 진행·완료·실패·과거 이력 GUI 구현
- 릴리스 빌드 성공
- `swift test`: 28개 테스트 통과
- 현재 Mac에서는 Full Disk Access가 없어 실제 Voice Memos DB 스키마 검증만 미완료
- LaunchAgent, GUI, Folder Action은 아직 사용자 환경에 설치하지 않음

## 1. 저장소 가져오기

```sh
git clone git@github.com:<사용자명>/macos-meeting-minutes.git
cd macos-meeting-minutes
```

`.build`는 Git에 포함하지 않습니다. 다른 Mac에서 새로 빌드합니다.

## 2. Xcode와 빌드 확인

```sh
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
xcodebuild -version
swift --version
swift test
swift build -c release
```

테스트가 실패하면 설치를 진행하지 말고 먼저 원인을 해결합니다.

## 3. Voice Memos 준비

1. iCloud를 사용한다면 기존 Voice Memos 동기화와 다운로드가 끝날 때까지 기다립니다.
2. Voice Memos 앱에 이름이 정확히 `회의록`인 폴더를 만듭니다.
3. 새 회의를 녹음한 뒤 처리할 녹음만 `회의록` 폴더로 이동합니다.
4. 자동 수집 LaunchAgent는 한 대의 Mac에서만 활성화합니다.

기존 Mac의 `collector/state.json`은 복사하지 않습니다. 새 Mac에서 전체 기존 녹음을 기준선으로 새로 등록해야 과거 녹음이 처리되지 않습니다.

## 4. 로컬 설정 파일 생성

실제 API 키는 Git에 커밋하지 않습니다.

```sh
mkdir -p "$HOME/Library/Application Support/MeetingMinutes"
cp Configuration/config.example.json \
  "$HOME/Library/Application Support/MeetingMinutes/config.json"
chmod 600 "$HOME/Library/Application Support/MeetingMinutes/config.json"
open -a TextEdit "$HOME/Library/Application Support/MeetingMinutes/config.json"
```

다음 값을 실제 값으로 변경합니다.

- `gemini.apiKey`
- `notion.apiKey`
- `notion.dataSourceID`
- 필요하면 `paths.inbox`
- `collector.voiceMemosFolderName`은 `회의록`으로 유지

키나 토큰을 Codex 대화에 붙여 넣지 않습니다.

## 5. inbox와 프로그램 설치

기본 설정 경로를 사용할 때:

```sh
mkdir -p "$HOME/Documents/MeetingRecordings"/{.incoming,.processing,completed,failed}

Scripts/install-launch-agent.sh \
  .build/release/meeting-minutes \
  "$HOME/Library/Application Support/MeetingMinutes/config.json"

Scripts/install-gui-app.sh .build/release/meeting-minutes-gui
```

SwiftPM 프롬프트·개인정보 정책 리소스 번들도 LaunchAgent 설치 스크립트가 실행 파일과 함께 복사합니다.

## 6. Full Disk Access 허용

시스템 설정 → 개인정보 보호 및 보안 → 전체 디스크 접근 권한에서 다음 파일을 추가하고 활성화합니다.

```text
~/Library/Application Support/MeetingMinutes/bin/meeting-minutes
```

권한 변경 후 관련 프로세스를 다시 실행합니다.

```sh
launchctl kickstart -k \
  "gui/$UID/com.local.meeting-minutes.voice-memo-collector"
```

이 권한 허용은 macOS 보안 UI에서 사용자가 직접 해야 합니다. 이후 진단과 코드 수정은 Codex가 수행합니다.

## 7. 현재 Mac용 Voice Memos 폴더 검증

첫 번째 성공한 수집은 기존 녹음의 기준선만 만듭니다. 다음 명령을 두 번 실행하면 두 번째 실행에서 폴더 메타데이터 형식까지 확인할 수 있습니다.

```sh
CLI="$HOME/Library/Application Support/MeetingMinutes/bin/meeting-minutes"
CONFIG="$HOME/Library/Application Support/MeetingMinutes/config.json"

"$CLI" collect --config "$CONFIG"
"$CLI" collect --config "$CONFIG"
```

두 번째 실행에서 `현재 macOS의 Voice Memos 폴더 메타데이터 형식을 지원하지 않습니다`가 나오면 다음을 실행합니다.

```sh
"$CLI" diagnose-voice-memos --schema-only \
  > /tmp/voice-memos-schema.json
```

`/tmp/voice-memos-schema.json`을 다음 Codex 작업에 제공하세요. 이 파일에는 테이블·컬럼 구조만 있으며 녹음 내용, 녹음 제목, 폴더 이름 같은 행 데이터는 포함되지 않습니다.

관련 구현 파일:

- `Sources/MeetingMinutesCLI/Infrastructure/VoiceMemos/VoiceMemoSchemaInspector.swift`
- `Sources/MeetingMinutesCLI/Infrastructure/VoiceMemos/VoiceMemoFolderMetadataStore.swift`
- `Sources/MeetingMinutesCLI/Infrastructure/Collector/FolderScopedVoiceMemoScanner.swift`

스키마가 다를 때는 전체 녹음 수집으로 우회하지 말고 읽기 전용 프로필을 추가한 뒤 fixture 테스트를 작성합니다.

## 8. Folder Action 연결

```sh
mkdir -p "$HOME/Library/Scripts/Folder Action Scripts"
osacompile \
  -o "$HOME/Library/Scripts/Folder Action Scripts/meeting-minutes.scpt" \
  Scripts/folder-action.applescript
```

`Folder Actions Setup`을 열어 설정의 `paths.inbox` 폴더에 `meeting-minutes.scpt`를 연결합니다. AppleScript는 기본 설치된 CLI와 `config.json` 경로를 자동으로 사용합니다.

## 9. 실제 동작 확인

1. Voice Memos에서 짧은 테스트 회의를 새로 녹음합니다.
2. 녹음 완료 후 `회의록` 폴더로 이동합니다.
3. 최대 두 번의 60초 수집 주기를 기다립니다.
4. 원본이 그대로 남아 있는지 확인합니다.
5. inbox를 거쳐 `completed` 또는 `failed`로 이동하는지 확인합니다.
6. GUI를 열어 진행 단계와 과거 기록을 확인합니다.
7. 업무 회의면 Notion 페이지가 한 번만 생성되는지 확인합니다.

```sh
open "$HOME/Applications/Meeting Minutes.app"
```

오류 확인:

```sh
tail -n 100 "$HOME/Library/Logs/MeetingMinutes/meeting-minutes.log"
tail -n 100 "$HOME/Library/Logs/MeetingMinutes/collector-launchd.log"
```

로그나 상태 파일을 Git에 커밋하지 않습니다.

## 다음 Codex 세션에 전달할 요청

```text
HANDOFF.md와 README.md를 읽고 이어서 진행해줘.
먼저 swift test를 실행하고, Full Disk Access가 허용된 Voice Memos 저장소에서
지정 폴더 필터를 검증해. 스키마가 다르면 schema-only 결과를 사용해 읽기 전용
어댑터와 테스트만 최소 수정하고, 전체 녹음으로 fallback하지 마.
```
