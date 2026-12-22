#!/bin/bash
# 이 Mac에서 릴리즈를 만든다: 검사 → 빌드 → Developer ID 서명 → 공증 → 검증 → 업데이트 서명 → GitHub 업로드.
#
# 사용법: scripts/release.sh [verify|draft|publish]   (기본 verify)
#   verify   서명·공증한 DMG를 만들고 검증만 한다. GitHub에는 아무것도 올리지 않는다.
#   draft    위 + 업데이트 서명, 비공개 초안 Release 생성.
#   publish  위 + 초안을 최신 Release로 공개. 설치된 앱에 업데이트로 표시된다.
#
# 작업 폴더의 내용은 쓰지 않는다. origin/main의 정확한 커밋을 새 폴더에 꺼내 그 안의 스크립트로 빌드한다.
# 키 파일은 WORKLOG_RELEASE_CREDENTIALS(기본 ~/.appstoreconnect/worktrail-developer-id)에서 읽는다.
set -euo pipefail
MODE="${1:-verify}"
[[ $# -le 1 && "$MODE" =~ ^(verify|draft|publish)$ ]] || { echo "사용법: $0 [verify|draft|publish]" >&2; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPOSITORY=RunaticMoon/worktrail

git -C "$ROOT" fetch --quiet "https://github.com/$REPOSITORY.git" main
COMMIT="$(git -C "$ROOT" rev-parse FETCH_HEAD)"
TAG="v$(git -C "$ROOT" show "$COMMIT:VERSION" | tr -d '[:space:]')"
if [[ "$MODE" != verify ]]; then
    # 오래 빌드한 뒤에 실패하지 않도록 먼저 확인한다. 게시 직전에 초안까지 다시 확인한다.
    ! gh release view "$TAG" --repo "$REPOSITORY" >/dev/null 2>&1 || { echo "$TAG Release가 이미 있습니다. VERSION을 올리세요." >&2; exit 1; }
fi

OUTPUT="$ROOT/.build/local-release/$TAG-${COMMIT:0:7}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/worklog-release.XXXXXX")"
trap 'echo "중단됨. 작업 폴더를 남겨 둡니다: $WORK" >&2' ERR
mkdir "$WORK/source"
git -C "$ROOT" archive "$COMMIT" | tar -x -C "$WORK/source"

echo "릴리즈 $TAG ($COMMIT) · $MODE"
# 빌드 중 Mac이 잠들지 않게 한다.
caffeinate -i bash "$WORK/source/distribution/build-local-release.sh" "$TAG" "$COMMIT" "$MODE"

rm -rf "$OUTPUT"; mkdir -p "$OUTPUT"
cp "$WORK/source/release/"* "$OUTPUT/"
rm -rf "$WORK"
echo "완료: $OUTPUT"
