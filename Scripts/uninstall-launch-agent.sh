#!/bin/zsh

set -euo pipefail

readonly label="com.local.meeting-minutes.voice-memo-collector"
readonly plist_path="$HOME/Library/LaunchAgents/$label.plist"
readonly installed_executable="$HOME/Library/Application Support/MeetingMinutes/bin/meeting-minutes"
readonly installed_resource_bundle="$HOME/Library/Application Support/MeetingMinutes/bin/MeetingMinutesAutomation_MeetingMinutesCLI.bundle"

/bin/launchctl bootout "gui/$UID" "$plist_path" >/dev/null 2>&1 || true
/bin/rm -f "$plist_path" "$installed_executable"
/bin/rm -rf -- "$installed_resource_bundle"

print "LaunchAgent와 설치된 실행 파일을 제거했습니다."
print "설정, 처리 이력, 회의록 결과와 로그는 보존했습니다."
