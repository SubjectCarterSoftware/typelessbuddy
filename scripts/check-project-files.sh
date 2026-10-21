#!/bin/zsh

# The Xcode project file is maintained by hand, so a new .swift file that is
# never registered in it silently never compiles. Fail loudly instead.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PBXPROJ="${REPO_ROOT}/MouthKeyboard.xcodeproj/project.pbxproj"

missing=()
for file in $(git -C "${REPO_ROOT}" ls-files '*.swift'); do
  if ! grep -qF -e "path = ${file:t};" -e "path = \"${file:t}\";" "${PBXPROJ}"; then
    missing+=("${file}")
  fi
done

if (( ${#missing} > 0 )); then
  echo "These Swift files are not registered in project.pbxproj and will not compile:" >&2
  printf '  %s\n' "${missing[@]}" >&2
  echo "Add each one to PBXBuildFile, PBXFileReference, its PBXGroup, and the target's Sources phase." >&2
  exit 1
fi
