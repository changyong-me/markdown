#!/bin/sh
# 한국어로 설정한 iPhone 시뮬레이터를 부팅한 뒤 저장소 루트에서 실행합니다.
set -eu

device=${1:?사용법: scripts/test-files.sh <부팅한 시뮬레이터 UDID>}
shift
group=$(xcrun simctl get_app_container "$device" com.apple.DocumentsApp groups |
  awk -F '\t' '$1 == "group.com.apple.FileProvider.LocalStorage" { print $2 }')
if [ -z "$group" ] || [ ! -d "$group/File Provider Storage" ]; then
  echo "시뮬레이터의 ‘나의 iPhone’ 저장 공간을 찾지 못했습니다." >&2
  exit 1
fi

TEST_RUNNER_FILES_ROOT="$group/File Provider Storage" \
  xcodebuild test -project Markdown.xcodeproj -scheme Markdown \
    -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
    '-only-testing:MarkdownUITests/EditorTests/editsOriginalFromFiles()' \
    '-only-testing:MarkdownUITests/EditorTests/retryAfterBackgroundSaveFailureOpensTheRequestedDocument()' \
    "$@"
