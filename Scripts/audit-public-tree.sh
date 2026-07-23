#!/bin/zsh

set -euo pipefail

readonly script_directory="${0:A:h}"
readonly project_directory="${script_directory:h}"
cd "$project_directory"

if ! /usr/bin/git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    print -u2 "Git 저장소에서 실행하세요."
    exit 69
fi

protected_file_count=0
while IFS= read -r -d $'\0' tracked_path; do
    lowercase_path="${tracked_path:l}"
    case "$lowercase_path" in
        .env.example|*/.env.example)
            continue
            ;;
        config.json|*/config.json|config.local.json|*/config.local.json|*.local.json|\
        .env|*/.env|.env.*|*/.env.*|handoff.local.md|local_status.md|\
        *.m4a|*.mp3|*.wav|*.aac|*.caf|*.aif|*.aiff|*.flac|*.ogg|*.opus|\
        *.mp4|*.mov|*.srt|*.vtt|*.db|*.db-wal|*.db-shm|*.sqlite|*.sqlite3|\
        *.sqlite-wal|*.sqlite-shm|*.partial|*.receipt|*.log|\
        meetingrecordings/*|recordings/*|.incoming/*|.processing/*|\
        completed/*|failed/*|collector/*|jobs/*|logs/*|\
        job.json|*/job.json|minutes.json|*/minutes.json|\
        collector.lock|*/collector.lock|collector/state.json|*/collector/state.json)
            (( protected_file_count += 1 ))
            ;;
    esac
done < <(/usr/bin/git ls-files --cached --others --exclude-standard -z)

if (( protected_file_count > 0 )); then
    print -u2 "보호 대상 로컬 파일 ${protected_file_count}개가 Git 공개 후보에 있습니다."
    print -u2 "파일명을 외부 로그에 출력하지 않았습니다. 로컬에서 git status로 확인하세요."
    exit 1
fi

readonly secret_pattern='AIza[0-9A-Za-z_-]{20,}|(secret|ntn)_[0-9A-Za-z_-]{12,}|ghp_[0-9A-Za-z]{20,}|github_pat_[0-9A-Za-z_]{20,}|sk-[0-9A-Za-z_-]{20,}|xox[baprs]-[0-9A-Za-z-]{20,}'
if /usr/bin/git grep --untracked -I -q -E "$secret_pattern" -- . || \
   /usr/bin/git grep --cached -I -q -E "$secret_pattern" -- .; then
    print -u2 "공개하면 안 되는 형태의 토큰이 추적 파일 또는 staging 영역에서 감지됐습니다."
    print -u2 "토큰 값과 파일명은 외부 로그에 출력하지 않았습니다. 키를 폐기한 뒤 로컬에서 확인하세요."
    exit 1
fi

readonly template_path="Configuration/config.example.json"
if /usr/bin/git check-ignore -q --no-index "$template_path"; then
    print -u2 "공개 config.example.json이 .gitignore에 가려졌습니다."
    exit 1
fi
if (( $+commands[jq] )); then
    if ! jq -e '
        (.gemini.apiKey | startswith("replace-with-")) and
        (.notion.apiKey | startswith("replace-with-")) and
        (.notion.dataSourceID | startswith("replace-with-"))
    ' "$template_path" >/dev/null; then
        print -u2 "config.example.json 형식 또는 placeholder를 확인하세요."
        exit 1
    fi
else
    readonly -a required_placeholders=(
        '"apiKey": "replace-with-gemini-api-key"'
        '"apiKey": "replace-with-notion-api-key"'
        '"dataSourceID": "replace-with-notion-data-source-id"'
    )
    for placeholder in "${required_placeholders[@]}"; do
        if ! /usr/bin/grep -F -q "$placeholder" "$template_path"; then
            print -u2 "config.example.json placeholder를 확인하세요."
            exit 1
        fi
    done
fi

readonly -a ignored_samples=(
    "config.json"
    "Configuration/config.json"
    "MeetingRecordings/private.m4a"
    "Recordings/CloudRecordings.db"
    ".incoming/example.partial"
    ".processing/private.wav"
    "completed/private.m4a"
    "failed/private.m4a"
    "collector/state.json"
    "jobs/example/minutes.json"
    ".env"
    "HANDOFF.local.md"
)
for sample_path in "${ignored_samples[@]}"; do
    if ! /usr/bin/git check-ignore -q --no-index "$sample_path"; then
        print -u2 ".gitignore 보호 규칙이 누락됐습니다: $sample_path"
        exit 1
    fi
done

/usr/bin/git diff --check
print "공개 저장소 점검을 통과했습니다."
print "커밋할 파일을 staging한 뒤 이 스크립트를 한 번 더 실행하세요."
