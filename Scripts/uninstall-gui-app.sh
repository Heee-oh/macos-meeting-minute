#!/bin/zsh

set -euo pipefail

readonly installed_app="$HOME/Applications/Meeting Minutes.app"
readonly trash_directory="$HOME/.Trash"

if [[ ! -e "$installed_app" ]]; then
    print "설치된 GUI 앱이 없습니다: $installed_app"
    exit 0
fi

/bin/mkdir -p "$trash_directory"
timestamp="$(/bin/date +%Y%m%d-%H%M%S)"
trashed_app="$trash_directory/Meeting Minutes.$timestamp.app"
/bin/mv "$installed_app" "$trashed_app"

print "GUI 앱을 휴지통으로 이동했습니다: $trashed_app"
print "CLI, LaunchAgent, 설정, 처리 이력과 로그는 보존했습니다."
