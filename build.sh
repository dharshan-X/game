#!/usr/bin/env bash
set -euo pipefail

# Automates Android APK builds via GitHub Actions and retrieves the signed APK into ./dist/.

WORKFLOW_FILE="build-android-apk.yml"
ARTIFACT_NAME="handpainted-open-world-apk"
BUILD_TYPE="debug"
OUT_DIR="dist"
BRANCH=""
DO_PUSH=false

usage() {
  cat <<'EOF'
Usage: ./build.sh [options]

Triggers the GitHub Actions Android APK workflow, streams build progress,
and downloads the built APK artifact into ./dist/.

Options:
  --debug            Build signed debug APK (default, sideload-ready)
  --release          Build release APK (uses repo release keystore secrets if set)
  --push             Push current git branch to origin before triggering build
  --branch <name>    Git branch/ref to build (defaults to current branch)
  --out <dir>        Output directory for downloaded artifact (default: dist)
  -h, --help         Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debug)   BUILD_TYPE="debug"; shift ;;
    --release) BUILD_TYPE="release"; shift ;;
    --push)    DO_PUSH=true; shift ;;
    --branch)  BRANCH="${2:-}"; shift 2 ;;
    --out)     OUT_DIR="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 2 ;;
  esac
done

for cmd in git gh; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: required command '$cmd' not found on PATH." >&2
    exit 1
  fi
done

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

if [[ -z "$BRANCH" ]]; then
  BRANCH="$(git rev-parse --abbrev-ref HEAD)"
fi

REMOTE_URL="$(git remote get-url origin)"
REPO_SLUG="$(echo "$REMOTE_URL" | sed -E 's#^(https?://github\.com/|git@github\.com:)##; s#\.git$##')"
OWNER="${REPO_SLUG%%/*}"

# Switch gh CLI to the repo owner account if available in local keyring.
if gh auth status 2>&1 | grep -q "account ${OWNER} "; then
  ACTIVE_USER="$(gh api user -q .login 2>/dev/null || true)"
  if [[ "$ACTIVE_USER" != "$OWNER" ]]; then
    echo "==> Switching gh CLI account to '${OWNER}' for ${REPO_SLUG}..."
    gh auth switch --user "$OWNER"
  fi
fi

if [[ "$DO_PUSH" == "true" ]]; then
  echo "==> Pushing branch '${BRANCH}' to origin..."
  git push -u origin "$BRANCH"
else
  LOCAL_SHA="$(git rev-parse HEAD)"
  REMOTE_SHA="$(git rev-parse "origin/${BRANCH}" 2>/dev/null || true)"
  if [[ "$LOCAL_SHA" != "$REMOTE_SHA" ]]; then
    echo "Warning: local HEAD differs from origin/${BRANCH}. Re-run with --push to build local changes."
  fi
fi

PREV_ID="$(gh run list --repo "$REPO_SLUG" --workflow "$WORKFLOW_FILE" --branch "$BRANCH" --limit 1 --json databaseId -q '.[0].databaseId // ""')"

echo "==> Triggering GitHub Actions '${WORKFLOW_FILE}' (${BUILD_TYPE}) on ${REPO_SLUG}@${BRANCH}..."
gh workflow run "$WORKFLOW_FILE" \
  --repo "$REPO_SLUG" \
  --ref "$BRANCH" \
  -f build_type="$BUILD_TYPE"

echo "==> Waiting for new workflow run to register..."
RUN_ID=""
for _ in $(seq 1 30); do
  sleep 2
  CANDIDATE="$(gh run list --repo "$REPO_SLUG" --workflow "$WORKFLOW_FILE" --branch "$BRANCH" --limit 1 --json databaseId -q '.[0].databaseId // ""')"
  if [[ -n "$CANDIDATE" && "$CANDIDATE" != "$PREV_ID" ]]; then
    RUN_ID="$CANDIDATE"
    break
  fi
done

if [[ -z "$RUN_ID" ]]; then
  echo "Error: timed out waiting for GitHub Actions run to appear." >&2
  exit 1
fi

RUN_URL="https://github.com/${REPO_SLUG}/actions/runs/${RUN_ID}"
echo "==> Watching run #${RUN_ID}: ${RUN_URL}"
gh run watch "$RUN_ID" --repo "$REPO_SLUG" --exit-status

mkdir -p "$OUT_DIR"
rm -f "${OUT_DIR}"/*.apk "${OUT_DIR}"/*.sha256
echo "==> Downloading artifact '${ARTIFACT_NAME}' into ${OUT_DIR}/..."
gh run download "$RUN_ID" \
  --repo "$REPO_SLUG" \
  --name "$ARTIFACT_NAME" \
  --dir "$OUT_DIR"

APK_PATH="$(find "$OUT_DIR" -maxdepth 2 -name '*.apk' | head -n 1)"
if [[ -z "$APK_PATH" || ! -f "$APK_PATH" ]]; then
  echo "Error: artifact downloaded but no .apk file found in ${OUT_DIR}/." >&2
  exit 1
fi

APK_SIZE="$(du -h "$APK_PATH" | cut -f1)"
echo ""
echo "APK BUILD COMPLETE!"
echo "  File: ${REPO_ROOT}/${APK_PATH} (${APK_SIZE})"
if [[ -f "${APK_PATH}.sha256" ]]; then
  echo "  SHA256: $(cat "${APK_PATH}.sha256")"
fi
echo "  Install on Android device: adb install -r \"${APK_PATH}\""
