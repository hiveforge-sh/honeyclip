#!/usr/bin/env bash
# Host driver (Git Bash): Linux proof of the Phase 26 ML wiring in a throwaway container (D-16).
# Rules: docker CLI only (Rancher Desktop engine), MSYS_NO_PATHCONV=1 on every docker command,
# containers are --rm, only honeyclip-linux-ml:26 is removed afterwards, no cache/image
# pruning, never touch the WSL runner distro. Context is the committed tree (git archive HEAD).
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
CLIP=build/test-media/face720_10s.mp4
[ -f "$CLIP" ] || bash tests/ml/make_test_media.sh || exit 1
CTX=$(mktemp -d "${TMPDIR:-/tmp}/honeyclip-linux-ml.XXXXXX")
git archive HEAD | tar -x -C "$CTX" || exit 1
mkdir -p "$CTX/test-media" && cp "$ROOT/$CLIP" "$CTX/test-media/"
WCTX=$(cygpath -m "$CTX")
MSYS_NO_PATHCONV=1 docker build -t honeyclip-linux-ml:26 -f "$WCTX/scripts/docker/Dockerfile.linux-ml" "$WCTX"
RC=$?
if [ $RC -eq 0 ]; then
  MSYS_NO_PATHCONV=1 docker run --rm honeyclip-linux-ml:26 bash /src/scripts/docker/linux-ml-checks.sh
  RC=$?
fi
[ -n "${KEEP_IMAGE:-}" ] || MSYS_NO_PATHCONV=1 docker image rm honeyclip-linux-ml:26 >/dev/null 2>&1
rm -rf "$CTX"
exit $RC
