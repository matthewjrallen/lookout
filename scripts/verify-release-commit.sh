#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

commit=$(git rev-parse "${1:?Pass the merged release commit}^{commit}")
tag=${2:?Pass the release tag}
[[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(\.[1-9][0-9]*)?$ ]]
git rev-list --first-parent origin/main | grep -Fx "$commit" >/dev/null

python3 - "$commit" "${tag#v}" <<'PY'
import plistlib
import subprocess
import sys

commit, version = sys.argv[1:]

def read(revision):
    return plistlib.loads(subprocess.check_output(
        ["git", "show", f"{revision}:Resources/Info.plist"]
    ))

current, previous = read(commit), read(commit + "^1")
release = current.get("LookoutReleaseVersion", current["CFBundleShortVersionString"])
old_release = previous.get("LookoutReleaseVersion", previous["CFBundleShortVersionString"])
parse_version = lambda text: tuple(map(int, text.split(".")))
if release != version or parse_version(release) <= parse_version(old_release) or (
    int(current["CFBundleVersion"]) <= int(previous["CFBundleVersion"])
):
    raise SystemExit("The reviewed main commit must introduce the matching version and a higher build.")
for extension in ("md", "html"):
    subprocess.run(["git", "cat-file", "-e", f"{commit}:docs/releases/{version}.{extension}"], check=True)
PY
