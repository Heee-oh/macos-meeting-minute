#!/bin/zsh

set -euo pipefail
umask 077

if (( $# > 1 )); then
    print -u2 "사용법: $0 [config.json 경로]"
    exit 64
fi

readonly script_directory="${0:A:h}"
readonly project_directory="${script_directory:h}"
readonly template_path="$project_directory/Configuration/config.example.json"
readonly default_directory="$HOME/Library/Application Support/MeetingMinutes"
readonly default_path="$default_directory/config.json"

destination_path="${1:-$default_path}"
destination_path="${destination_path:A}"
destination_directory="${destination_path:h}"

if [[ ! -f "$template_path" || -L "$template_path" ]]; then
    print -u2 "공개 설정 템플릿을 찾을 수 없습니다: $template_path"
    exit 66
fi

if [[ -e "$destination_path" || -L "$destination_path" ]]; then
    print -u2 "기존 설정을 덮어쓰지 않았습니다: $destination_path"
    exit 73
fi

/bin/mkdir -p "$destination_directory"
if [[ "$destination_directory" == "$default_directory" ]]; then
    /bin/chmod 700 "$destination_directory"
fi

temporary_path="$(/usr/bin/mktemp "$destination_directory/.config.json.XXXXXX")"
cleanup() {
    /bin/rm -f -- "$temporary_path"
}
trap cleanup EXIT

/bin/cp "$template_path" "$temporary_path"
/bin/chmod 600 "$temporary_path"

# Recheck immediately before publishing so a concurrently created config is preserved.
if [[ -e "$destination_path" || -L "$destination_path" ]]; then
    print -u2 "기존 설정을 덮어쓰지 않았습니다: $destination_path"
    exit 73
fi

/bin/mv -n "$temporary_path" "$destination_path"
if [[ -e "$temporary_path" ]]; then
    print -u2 "기존 설정을 덮어쓰지 않았습니다: $destination_path"
    exit 73
fi
trap - EXIT

print "설정 템플릿을 만들었습니다: $destination_path"
print "API 키와 Notion 대상을 GUI에서 입력하거나 이 파일의 placeholder를 교체하세요."
print "이 파일은 공개 저장소에 추가하지 마세요."
