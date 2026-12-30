#!/usr/bin/env bash
set -euo pipefail

# MotionFX SemVer version bump helper
# Usage:
#   ./scripts/bump-version.sh current
#   ./scripts/bump-version.sh patch        # 修復 bug:      1.0.45 -> 1.0.46
#   ./scripts/bump-version.sh minor        # 新增少數功能:  1.0.45 -> 1.1.0
#   ./scripts/bump-version.sh major        # 大規模整改:    1.0.45 -> 2.0.0
#   ./scripts/bump-version.sh set X.Y.Z [--force]

ROOT_DIR="${MOTIONFX_ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
VERSION_FILE="${ROOT_DIR}/VERSION"
PROJECT_YML="${ROOT_DIR}/project.yml"

if [[ ! -f "$VERSION_FILE" ]]; then
  echo "ERROR: Missing VERSION file at $VERSION_FILE" >&2
  exit 1
fi

CUR="$(tr -d '[:space:]' < "$VERSION_FILE")"
if [[ ! "$CUR" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
  echo "ERROR: Invalid SemVer in VERSION: '$CUR'" >&2
  exit 1
fi

MAJOR="${BASH_REMATCH[1]}"
MINOR="${BASH_REMATCH[2]}"
PATCH="${BASH_REMATCH[3]}"

CMD="${1:-current}"
FORCE="false"
if [[ "${3:-}" == "--force" || "${2:-}" == "--force" ]]; then
  FORCE="true"
fi

case "$CMD" in
  current)
    echo "$CUR"
    exit 0
    ;;
  patch)
    NEXT="${MAJOR}.${MINOR}.$((PATCH + 1))"
    ;;
  minor)
    NEXT="${MAJOR}.$((MINOR + 1)).0"
    ;;
  major)
    NEXT="$((MAJOR + 1)).0.0"
    ;;
  set)
    TARGET="${2:-}"
    if [[ ! "$TARGET" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
      echo "ERROR: 'set' requires strict SemVer MAJOR.MINOR.PATCH, got '$TARGET'" >&2
      exit 1
    fi
    NM="${BASH_REMATCH[1]}"
    Nm="${BASH_REMATCH[2]}"
    NP="${BASH_REMATCH[3]}"
    if [[ "$FORCE" != "true" ]]; then
      if (( NM < MAJOR )) || (( NM == MAJOR && Nm < MINOR )) || (( NM == MAJOR && Nm == MINOR && NP <= PATCH )); then
        echo "ERROR: Refusing downgrade or no-op ($CUR -> $TARGET). Pass --force to override." >&2
        exit 1
      fi
    fi
    NEXT="$TARGET"
    ;;
  *)
    echo "Usage: $0 {current|patch|minor|major|set X.Y.Z [--force]}" >&2
    exit 1
    ;;
esac

printf '%s\n' "$NEXT" > "$VERSION_FILE"

if [[ -f "$PROJECT_YML" ]]; then
  python3 - "$PROJECT_YML" "$NEXT" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
nxt = sys.argv[2]
txt = p.read_text(encoding="utf-8")
updated, count = re.subn(
    r'(MARKETING_VERSION:\s*")\d+\.\d+\.\d+(")',
    rf'\g<1>{nxt}\2',
    txt,
    count=1,
)
if count != 1:
    sys.exit(f"ERROR: Could not find MARKETING_VERSION in {p}")
p.write_text(updated, encoding="utf-8")
PY
fi

echo "Updated version: ${CUR} -> ${NEXT} (VERSION & project.yml)"
