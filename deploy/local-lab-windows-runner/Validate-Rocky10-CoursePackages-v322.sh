#!/usr/bin/env bash
# NextGen v322: validate the minimal course RPMs against Rocky Linux 10.3 repositories.
# Read-only with respect to installed packages: this script never installs or removes packages.
set -Eeuo pipefail

SCRIPT_VERSION="v322"
MANIFEST=""
COURSE=""
ALL_COURSES=0
REPORT="./nextgen-rpm-availability-report.json"

usage() {
  cat <<'USAGE'
Usage:
  sudo bash Validate-Rocky10-CoursePackages-v322.sh --manifest /path/LOCAL_LAB_INSTALL_MANIFEST_JSON.json --all
  sudo bash Validate-Rocky10-CoursePackages-v322.sh --manifest /path/manifest.json --course devops

Options:
  --manifest PATH   JSON file containing guest_packages_by_course
  --all             Validate all five supported course package lists
  --course KEY      Validate one course key
  --report PATH     JSON report output (default: ./nextgen-rpm-availability-report.json)

This is a validation-only check. It refreshes DNF metadata but does not install packages.
USAGE
}

while (($#)); do
  case "$1" in
    --manifest) MANIFEST="${2:?Missing manifest path}"; shift 2 ;;
    --course) COURSE="${2:?Missing course key}"; shift 2 ;;
    --all) ALL_COURSES=1; shift ;;
    --report) REPORT="${2:?Missing report path}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ -n "$MANIFEST" && -f "$MANIFEST" ]] || { echo "ERROR: --manifest must point to an existing JSON file." >&2; exit 2; }
[[ -x "$(command -v dnf || true)" ]] || { echo "ERROR: dnf is required." >&2; exit 3; }
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 is required. The v322 Kickstart installs it." >&2; exit 3; }
command -v rpm >/dev/null 2>&1 || { echo "ERROR: rpm is required." >&2; exit 3; }

if [[ ! -r /etc/rocky-release ]] || ! grep -Eq '^Rocky Linux release 10(\.3)?([[:space:]]|$)' /etc/rocky-release; then
  echo "ERROR: This validator is intended for Rocky Linux 10 / 10.3." >&2
  [[ -r /etc/rocky-release ]] && cat /etc/rocky-release >&2 || true
  exit 3
fi

COURSE_KEYS=(devops devsecops_practitioner advanced_devsecops genai_llm_practitioner ai_powered_devsecops)
if (( ALL_COURSES )); then
  [[ -z "$COURSE" ]] || { echo "ERROR: Use --all or --course, not both." >&2; exit 2; }
  SELECTED_KEYS=("${COURSE_KEYS[@]}")
else
  [[ -n "$COURSE" ]] || { echo "ERROR: Specify --all or --course." >&2; usage >&2; exit 2; }
  valid=0
  for key in "${COURSE_KEYS[@]}"; do [[ "$COURSE" == "$key" ]] && valid=1; done
  (( valid )) || { echo "ERROR: Unsupported course key: $COURSE" >&2; exit 2; }
  SELECTED_KEYS=("$COURSE")
fi

# Extract package names with Python's JSON parser; never eval or source JSON as shell.
extract_packages() {
  local key="$1"
  python3 - "$MANIFEST" "$key" <<'PYJSON'
import json, re, sys
path, key = sys.argv[1], sys.argv[2]
with open(path, encoding='utf-8') as f:
    data = json.load(f)
items = data.get('guest_packages_by_course', {}).get(key)
if not isinstance(items, list) or not items:
    raise SystemExit(f'Missing or empty package list for {key}')
if len(items) > 50:
    raise SystemExit(f'Too many packages for {key}: {len(items)}')
seen=set()
for item in items:
    if not isinstance(item, str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._+:-]{0,79}', item):
        raise SystemExit(f'Invalid RPM package identifier in {key}: {item!r}')
    if item in seen:
        raise SystemExit(f'Duplicate RPM package in {key}: {item}')
    seen.add(item)
    print(item)
PYJSON
}

printf 'Refreshing DNF repository metadata...\n'
dnf -q makecache

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT
printf '{\n  "schema_version": 1,\n  "validator": "%s",\n  "rocky_release": "%s",\n  "checked_at_utc": "%s",\n  "validation_only": true,\n  "courses": {\n' "$SCRIPT_VERSION" "$(tr -d '\n' </etc/rocky-release)" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$TMP"

overall_fail=0
course_index=0
for key in "${SELECTED_KEYS[@]}"; do
  mapfile -t pkgs < <(extract_packages "$key") || { echo "ERROR: Could not read package list for $key" >&2; exit 4; }
  ((${#pkgs[@]} > 0)) || { echo "ERROR: No packages found for $key" >&2; exit 4; }
  ((course_index++))
  (( course_index > 1 )) && printf ',\n' >> "$TMP"
  printf '    "%s": {"package_count": %d, "packages": [' "$key" "${#pkgs[@]}" >> "$TMP"
  pkg_index=0
  course_fail=0
  for pkg in "${pkgs[@]}"; do
    ((pkg_index++))
    available=0
    # dnf list --available works without adding dnf-plugins-core/repoquery as a dependency.
    output="$(dnf -q list --available "$pkg" 2>&1 || true)"
    if printf '%s\n' "$output" | awk -v p="$pkg" '$1 ~ ("^" p "\\.") { found=1 } END { exit !found }'; then
      available=1
      status="available"
      printf '  [AVAILABLE] %s / %s\n' "$key" "$pkg"
    else
      status="missing"
      course_fail=1
      overall_fail=1
      printf '  [MISSING]   %s / %s\n' "$key" "$pkg"
    fi
    (( pkg_index > 1 )) && printf ',' >> "$TMP"
    printf '{"name":"%s","status":"%s","installed":' "$pkg" "$status" >> "$TMP"
    if rpm -q "$pkg" >/dev/null 2>&1; then printf 'true}' >> "$TMP"; else printf 'false}' >> "$TMP"; fi
  done
  if (( course_fail )); then course_status="failed"; else course_status="passed"; fi
  printf '], "status": "%s"}' "$course_status" >> "$TMP"
done

if (( overall_fail )); then final_status="failed"; else final_status="passed"; fi
printf '\n  },\n  "overall_status": "%s"\n}\n' "$final_status" >> "$TMP"
mkdir -p "$(dirname "$REPORT")"
cp "$TMP" "$REPORT"
printf '\nOverall package availability: %s\nReport: %s\n' "$final_status" "$REPORT"
if (( overall_fail )); then
  echo "One or more package names are unavailable in the enabled Rocky Linux repositories. Do not save this manifest as production-ready until reviewed." >&2
  exit 10
fi
