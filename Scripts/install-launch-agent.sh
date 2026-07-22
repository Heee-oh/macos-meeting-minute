#!/bin/zsh

set -euo pipefail

readonly label="com.local.meeting-minutes.voice-memo-collector"
readonly application_directory="$HOME/Library/Application Support/MeetingMinutes"
readonly binary_directory="$application_directory/bin"
readonly installed_executable="$binary_directory/meeting-minutes"
readonly resource_bundle_name="MeetingMinutesAutomation_MeetingMinutesCLI.bundle"
readonly installed_resource_bundle="$binary_directory/$resource_bundle_name"
readonly agents_directory="$HOME/Library/LaunchAgents"
readonly plist_path="$agents_directory/$label.plist"
readonly logs_directory="$HOME/Library/Logs/MeetingMinutes"
readonly launchd_log="$logs_directory/collector-launchd.log"

if (( $# < 1 || $# > 2 )); then
    print -u2 "사용법: $0 <meeting-minutes 실행 파일> [config.json]"
    exit 64
fi

executable_source="${1:A}"
resource_bundle_source="${executable_source:h}/$resource_bundle_name"
config_source="${2:-$application_directory/config.json}"
config_path="${config_source:A}"

if [[ ! -f "$executable_source" || ! -x "$executable_source" ]]; then
    print -u2 "실행 가능한 meeting-minutes 파일을 찾을 수 없습니다: $executable_source"
    exit 66
fi
if [[ ! -d "$resource_bundle_source" || -L "$resource_bundle_source" ]]; then
    print -u2 "SwiftPM 리소스 번들을 찾을 수 없습니다: $resource_bundle_source"
    exit 66
fi
if [[ ! -f "$config_path" || ! -r "$config_path" ]]; then
    print -u2 "읽을 수 있는 설정 파일을 찾을 수 없습니다: $config_path"
    exit 66
fi

/bin/mkdir -p "$binary_directory" "$agents_directory" "$logs_directory"
/bin/chmod 700 "$application_directory" "$binary_directory" "$logs_directory"

binary_temporary="$(/usr/bin/mktemp "$binary_directory/.meeting-minutes.XXXXXX")"
resource_temporary="$(/usr/bin/mktemp -d "$binary_directory/.resources.XXXXXX")"
plist_temporary="$(/usr/bin/mktemp "$agents_directory/.$label.XXXXXX")"
cleanup() {
    /bin/rm -f "$binary_temporary" "$plist_temporary"
    /bin/rm -rf -- "$resource_temporary"
}
trap cleanup EXIT

/bin/cp "$executable_source" "$binary_temporary"
/bin/chmod 700 "$binary_temporary"
/bin/cp -R "$resource_bundle_source" "$resource_temporary/$resource_bundle_name"
/bin/chmod -R go-rwx "$resource_temporary/$resource_bundle_name"

/usr/bin/plutil -create xml1 "$plist_temporary"
/usr/bin/plutil -insert Label -string "$label" "$plist_temporary"
/usr/bin/plutil -insert ProgramArguments -array "$plist_temporary"
/usr/bin/plutil -insert ProgramArguments.0 -string "$installed_executable" "$plist_temporary"
/usr/bin/plutil -insert ProgramArguments.1 -string "collect" "$plist_temporary"
/usr/bin/plutil -insert ProgramArguments.2 -string "--config" "$plist_temporary"
/usr/bin/plutil -insert ProgramArguments.3 -string "$config_path" "$plist_temporary"
/usr/bin/plutil -insert StartInterval -integer 60 "$plist_temporary"
/usr/bin/plutil -insert RunAtLoad -bool true "$plist_temporary"
/usr/bin/plutil -insert KeepAlive -bool false "$plist_temporary"
/usr/bin/plutil -insert ProcessType -string "Background" "$plist_temporary"
/usr/bin/plutil -insert LowPriorityIO -bool true "$plist_temporary"
/usr/bin/plutil -insert StandardOutPath -string "$launchd_log" "$plist_temporary"
/usr/bin/plutil -insert StandardErrorPath -string "$launchd_log" "$plist_temporary"
/usr/bin/plutil -lint "$plist_temporary"
/bin/chmod 600 "$plist_temporary"

/bin/launchctl bootout "gui/$UID" "$plist_path" >/dev/null 2>&1 || true
/bin/rm -rf -- "$installed_resource_bundle"
/bin/mv "$resource_temporary/$resource_bundle_name" "$installed_resource_bundle"
/bin/mv -f "$binary_temporary" "$installed_executable"
/bin/mv -f "$plist_temporary" "$plist_path"
/bin/launchctl enable "gui/$UID/$label"
/bin/launchctl bootstrap "gui/$UID" "$plist_path"

print "LaunchAgent를 설치했습니다: $plist_path"
print "Full Disk Access에 다음 실행 파일을 추가하세요: $installed_executable"
print "상태 확인: launchctl print gui/$UID/$label"
