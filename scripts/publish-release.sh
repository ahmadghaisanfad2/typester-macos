#!/bin/bash
set -euo pipefail

# Build a local DMG and publish it as a GitHub Release.
# Does not use GitHub Actions (useful when Actions minutes are exhausted).
# Uses githubOwner/githubRepo from Models.swift so origin+upstream remotes don't confuse `gh`.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR"

eval "$(python3 - <<'PY'
import re
from pathlib import Path
text = Path("Sources/TypesterLogic/Models.swift").read_text()
version = re.search(r'appVersion\s*=\s*"([^"]+)"', text)
owner = re.search(r'githubOwner\s*=\s*"([^"]+)"', text)
repo = re.search(r'githubRepo\s*=\s*"([^"]+)"', text)
if not version:
    raise SystemExit("Could not find appVersion in Models.swift")
if not owner or not repo:
    raise SystemExit("Could not find githubOwner/githubRepo in Models.swift")
print(f'VERSION="{version.group(1)}"')
print(f'GH_REPO="{owner.group(1)}/{repo.group(1)}"')
PY
)"

TAG="v${VERSION}"
APP_NAME="Alir"
# One DMG per release, named Alir-x.y.z.dmg. Typester ≤1.25 updaters take the
# last .dmg asset unless one starts with "typester", so never attach a second DMG.
DMG_PATH="$PROJECT_DIR/dist/${APP_NAME}-${VERSION}.dmg"
INSTALL_NOTES="$SCRIPT_DIR/release-install-notes.md"
NOTES_FILE="$(mktemp)"

cleanup() {
    rm -f "$NOTES_FILE"
}
trap cleanup EXIT

echo "==> Publishing ${APP_NAME} ${VERSION} (${TAG}) to ${GH_REPO}"

# Keep build-release.sh VERSION in sync
if grep -q '^VERSION=' "$SCRIPT_DIR/build-release.sh"; then
    sed -i.bak "s/^VERSION=.*/VERSION=\"${VERSION}\"/" "$SCRIPT_DIR/build-release.sh"
    rm -f "$SCRIPT_DIR/build-release.sh.bak"
fi

echo "==> Building release DMG..."
"$SCRIPT_DIR/build-release.sh"

if [[ ! -f "$DMG_PATH" ]]; then
    echo "ERROR: Expected DMG not found at $DMG_PATH" >&2
    exit 1
fi

if ! command -v gh >/dev/null 2>&1; then
    echo "ERROR: gh CLI is required. Install from https://cli.github.com/" >&2
    exit 1
fi

# Release notes: the matching CHANGELOG.md section (when present) followed by
# the shared install / Gatekeeper / upgrade text.
python3 - "$PROJECT_DIR/CHANGELOG.md" "$VERSION" "$INSTALL_NOTES" "$NOTES_FILE" "$APP_NAME" <<'PY'
import re
import sys
from pathlib import Path

changelog_path, version, install_path, notes_path, app_name = sys.argv[1:6]
install = Path(install_path).read_text().replace("__VERSION__", version)
section = "Local release built with `scripts/build-release.sh` and published with `scripts/publish-release.sh`."
changelog = Path(changelog_path)
if changelog.is_file():
    pattern = rf"^## \[{re.escape(version)}\][^\n]*\n(.*?)(?=^## |\Z)"
    match = re.search(pattern, changelog.read_text(), flags=re.M | re.S)
    if match:
        section = match.group(1).strip()
        print(f"Using CHANGELOG.md notes for {version}")
Path(notes_path).write_text(f"## {app_name} {version}\n\n{section}\n\n{install}")
PY

if gh release view "$TAG" --repo "$GH_REPO" >/dev/null 2>&1; then
    echo "==> Release ${TAG} already exists — uploading/replacing DMG asset..."
    gh release upload "$TAG" "$DMG_PATH" --repo "$GH_REPO" --clobber
else
    echo "==> Creating GitHub release ${TAG}..."
    gh release create "$TAG" "$DMG_PATH" \
        --repo "$GH_REPO" \
        --title "${APP_NAME} ${VERSION}" \
        --notes-file "$NOTES_FILE"
fi

echo ""
echo "==> Published ${TAG}"
echo "    Release page: $(gh release view "$TAG" --repo "$GH_REPO" --json url -q .url)"
echo "    Asset: $DMG_PATH"
echo ""
echo "Logged-in users can download from the release page. Check for Updates needs a public repo (or auth)."
