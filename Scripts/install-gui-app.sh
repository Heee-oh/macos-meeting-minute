#!/bin/zsh

set -euo pipefail

readonly applications_directory="$HOME/Applications"
readonly installed_app="$applications_directory/Meeting Minutes.app"

if (( $# != 1 )); then
    print -u2 "사용법: $0 <meeting-minutes-gui 실행 파일>"
    exit 64
fi

gui_source="${1:A}"
if [[ ! -f "$gui_source" || ! -x "$gui_source" ]]; then
    print -u2 "실행 가능한 meeting-minutes-gui 파일을 찾을 수 없습니다: $gui_source"
    exit 66
fi

/bin/mkdir -p "$applications_directory"
temporary_root="$(/usr/bin/mktemp -d "$applications_directory/.meeting-minutes-gui.XXXXXX")"
temporary_app="$temporary_root/Meeting Minutes.app"
temporary_macos="$temporary_app/Contents/MacOS"
temporary_plist="$temporary_app/Contents/Info.plist"

cleanup() {
    /bin/rm -rf -- "$temporary_root"
}
trap cleanup EXIT

/bin/mkdir -p "$temporary_macos"
/bin/cp "$gui_source" "$temporary_macos/Meeting Minutes"
/bin/chmod 700 "$temporary_macos/Meeting Minutes"

/usr/bin/plutil -create xml1 "$temporary_plist"
/usr/bin/plutil -insert CFBundleDevelopmentRegion -string "ko" "$temporary_plist"
/usr/bin/plutil -insert CFBundleDisplayName -string "회의록 자동화" "$temporary_plist"
/usr/bin/plutil -insert CFBundleExecutable -string "Meeting Minutes" "$temporary_plist"
/usr/bin/plutil -insert CFBundleIdentifier -string "com.local.meeting-minutes.gui" "$temporary_plist"
/usr/bin/plutil -insert CFBundleInfoDictionaryVersion -string "6.0" "$temporary_plist"
/usr/bin/plutil -insert CFBundleName -string "Meeting Minutes" "$temporary_plist"
/usr/bin/plutil -insert CFBundlePackageType -string "APPL" "$temporary_plist"
/usr/bin/plutil -insert CFBundleShortVersionString -string "1.0.0" "$temporary_plist"
/usr/bin/plutil -insert CFBundleVersion -string "1" "$temporary_plist"
/usr/bin/plutil -insert LSMinimumSystemVersion -string "13.0" "$temporary_plist"
/usr/bin/plutil -insert NSAppleEventsUsageDescription -string \
  "선택한 녹음 폴더에 회의록 Folder Action을 연결하기 위해 사용합니다." \
  "$temporary_plist"
/usr/bin/plutil -insert NSHighResolutionCapable -bool true "$temporary_plist"
/usr/bin/plutil -lint "$temporary_plist"

/usr/bin/codesign --force --sign - "$temporary_app"

if [[ -e "$installed_app" ]]; then
    timestamp="$(/bin/date +%Y%m%d-%H%M%S)"
    backup_app="$applications_directory/Meeting Minutes.$timestamp.backup.app"
    /bin/mv "$installed_app" "$backup_app"
    print "기존 앱을 보존했습니다: $backup_app"
fi

/bin/mv "$temporary_app" "$installed_app"
print "GUI 앱을 설치했습니다: $installed_app"
print "Finder 또는 Spotlight에서 '회의록 자동화'를 실행하세요."
