# 다른 Mac 작업 인수인계

이 문서는 공개 저장소를 다른 Mac에서 빌드·설치하거나 개발을 이어가기 위한
체크리스트입니다. 먼저 전체 설명은 [README.md](README.md)를 읽으세요. 개별 Mac의
녹음 이름·처리 건수·Notion ID·로그 같은 운영 정보는 이 파일에 기록하지 않습니다.
로컬 메모가 필요하면 Git에서 제외되는 `HANDOFF.local.md`를 사용하세요.

## 구현 상태

- Swift CLI와 SwiftUI GUI 구현 완료
- `launchd` 60초 단발 수집 구현 완료
- Voice Memos 원본은 변경하지 않고 inbox로 복사
- `회의록` 논리 폴더에 속한 녹음만 읽는 메타데이터 필터 구현
- 최초 실행 시 전체 기존 `.m4a`를 기준선으로 기록하고 처리하지 않음
- Gemini 결과 저장 후 Notion만 재시도하는 복구 흐름 구현
- 진행·완료·실패·과거 이력 GUI 구현
- 릴리스 빌드 성공
- `swift test`: 43개 테스트 통과
- macOS 26.5.2의 Voice Memos 14 실제 DB 스키마와 `회의록` 폴더 필터 검증 완료
- `ZFOLDER.ZENCRYPTEDNAME`과 `ZCLOUDRECORDING.ZFOLDER` 형식의 읽기 전용 프로필 및 fixture 테스트 추가
- Gemini 3.6 Interactions가 거부하는 응답 스키마의 `maxItems`를 제거하고, 생성 결과 배열은 로컬에서 100개로 제한
- GUI에서 Gemini 키, Notion 토큰·대상 ID, 수동 녹음 폴더를 편집하는 설정 시트 구현
- 설정 GUI는 기존 키를 다시 로드하지 않고 저장 여부만 표시하며, 기존 JSON 보존·권한 `600` 저장·하위 폴더 생성·Folder Action 재연결을 수행
- 설정 GUI에서 Notion Title·중복 방지 Rich text 속성 이름을 지정하고, 저장 시 Title 이름 변경과 누락된 Rich text 속성 추가를 API로 적용
- 설정 GUI에서 생성 날짜·회의 날짜·원본 파일명 속성을 여러 개 추가하고 새 페이지 값을 자동 입력
- 메인 화면의 Voice Memos 폴더 문구 제거
- 같은 이름의 기존 속성 타입이 다르면 데이터 보호를 위해 자동 변환하지 않고 저장을 중단하며, 공개 config 템플릿 검증을 포함한 전체 43개 테스트 통과

## 1. 저장소 가져오기

```sh
git clone https://github.com/Heee-oh/macos-meeting-minute.git
cd macos-meeting-minute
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
Scripts/init-config.sh
```

이 명령은 `Configuration/config.example.json`을 저장소 밖의 기본 설정 경로로 복사하고
권한을 `600`으로 제한합니다. 기존 설정은 덮어쓰지 않습니다. 실제 값은 설치한 GUI의
`설정` 화면에서 입력하거나 로컬 파일을 직접 편집합니다.

다음 값을 실제 값으로 변경합니다.

- `gemini.apiKey`
- `notion.apiKey`
- `notion.dataSourceID`
- 필요하면 `paths.inbox`
- `collector.voiceMemosFolderName`은 `회의록`으로 유지

키나 토큰을 Codex 대화에 붙여 넣지 않습니다.

`notion.dataSourceID`에는 일반 페이지 ID가 아니라 데이터 소스 ID를 넣어야 합니다.
데이터베이스 ID만 알고 있고 데이터 소스가 하나라면 `dataSourceID` 대신
`databaseID`를 설정하면 실행 시 자동으로 해석합니다. 일반 페이지를 보관 위치로
사용하려면 먼저 그 페이지 아래에 데이터베이스를 만듭니다. 속성은 직접 추가하거나,
GUI 설정에서 이름을 지정하고 `저장 및 적용`을 눌러 다음 필수 구성을 맞출 수 있습니다.

- 설정의 `titleProperty`와 같은 이름의 Title 속성
- 설정의 `sourceHashProperty`와 같은 이름의 Rich text 속성
- `additionalProperties`에 설정한 생성 날짜·회의 날짜·원본 파일명 속성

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

CLI를 다시 빌드해 설치 파일을 교체하면 기존 Full Disk Access의 코드 서명 승인이
무효화될 수 있습니다. 설치 후 저장소 권한 오류가 다시 발생하면 기존 항목을 제거하고
같은 경로의 새 `meeting-minutes` 파일을 다시 추가·활성화합니다.

Voice Memos 저장소를 읽지 않고 사용자가 접근 가능한 inbox에 파일을 직접 넣는 수동
모드를 선택하면 Full Disk Access 없이 Folder Action만 사용할 수 있습니다. 이때 자동
수집기를 다음처럼 비활성화합니다.

```sh
launchctl disable "gui/$UID/com.local.meeting-minutes.voice-memo-collector"
launchctl bootout "gui/$UID" \
  "$HOME/Library/LaunchAgents/com.local.meeting-minutes.voice-memo-collector.plist"
```

`Scripts/install-launch-agent.sh`로 CLI를 갱신하면 수집기가 다시 활성화되므로 수동
모드를 유지할 때는 설치 직후 위 두 명령을 다시 실행합니다.

## 7. Voice Memos 폴더 검증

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

2026-07-23에 검증한 macOS 26.5.2의 현재 형식은 다음과 같습니다.

- DB: `Recordings/CloudRecordings.db`
- 폴더: `ZFOLDER.ZENCRYPTEDNAME`, 기본 키 `ZFOLDER.Z_PK`
- 녹음 연결: `ZCLOUDRECORDING.ZFOLDER`
- 파일 매칭: `ZCLOUDRECORDING.ZPATH` 우선, 구형 형식은 `ZUNIQUEID` fallback

Apple의 `VoiceMemos14.mom`에서 `encryptedName`은 로컬 `NSString`이고 값 변환기는
없으며 CloudKit 암호화 속성으로 표시됩니다. 따라서 로컬 DB에서는 바인딩된 문자열로
읽기 전용 비교합니다.

## 8. Folder Action 연결

```sh
mkdir -p "$HOME/Library/Scripts/Folder Action Scripts"
osacompile \
  -o "$HOME/Library/Scripts/Folder Action Scripts/meeting-minutes.scpt" \
  Scripts/folder-action.applescript
```

`Folder Actions Setup`을 열어 설정의 `paths.inbox` 폴더에 `meeting-minutes.scpt`를 연결합니다. AppleScript는 기본 설치된 CLI와 `config.json` 경로를 자동으로 사용합니다.

내보낸 녹음 파일을 설정한 inbox 바로 아래에 넣으면 Folder Action이 처리합니다.
`.incoming`은 내부 복사 경로이므로 직접 넣지 않습니다.

설치된 GUI의 도구막대 `설정` 버튼에서 API 키, Notion 대상, 수동 녹음 폴더를 변경할
수 있습니다. 기존 키는 입력칸에 표시하지 않으며 빈 칸으로 저장하면 유지됩니다. 폴더
변경 저장 시 새 폴더의 하위 폴더를 만들고 Folder Action을 재연결합니다. 최초 저장 시
`System Events` 자동화 권한을 허용해야 하며, 거부하면 수동 연결 안내가 표시됩니다.
같은 화면에서 Title과 중복 방지 Rich text 속성 이름을 지정하고, 생성 날짜·회의 날짜·
원본 파일명 속성을 여러 개 추가할 수 있습니다. 저장할 때 기존 Title 이름을 맞추고
누락된 속성을 생성하지만, 같은 이름의 다른 타입 속성은 데이터 보호를 위해 변환하거나
삭제하지 않습니다.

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
먼저 git status와 swift test를 확인하고, 공개 저장소에는 API 키, 녹음 이름·내용,
Notion ID, 로그와 로컬 작업 상태를 출력하거나 추가하지 마.
```
