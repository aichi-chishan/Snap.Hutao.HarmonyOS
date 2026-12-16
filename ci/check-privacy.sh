#!/usr/bin/env bash
# Check the complete Git index, including forced additions. Never print paths or matching lines.
set -euo pipefail
export LC_ALL=C
root=$(git rev-parse --show-toplevel)
cd "$root"

reject() {
  echo "Privacy check failed: $1. Review the index locally before sharing." >&2
  exit 1
}

# Keep critical exclusions even when a local ignore file has been edited.
local_files=$(git ls-files -- build-profile.json5 local.properties '.local/**' '.debug/**' \
  'example/**' 'signing/**' '.signing/**' '*.p12' '*.pfx' '*.p7b' '*.key' '*.jks' \
  '*.keystore' '*.hap' '*.htrace' '*.ftrace')
[[ -z "$local_files" ]] || reject "local-only files"
# Use project rules only, independent of a contributor's global excludes or .git/info/exclude.
ignored=$(git ls-files --cached --ignored --exclude-per-directory=.gitignore)
[[ -z "$ignored" ]] || reject "tracked files match repository ignore rules"

check_text() {
  local reason=$1 pattern=$2 status
  shift 2
  if git grep --cached -I -i -q -E -e "$pattern" -- "$@"; then
    reject "$reason"
  else
    status=$?
    # 1 means no match. Missing objects and invalid patterns must fail the check.
    if [[ $status != 1 ]]; then exit "$status"; fi
  fi
}

# A HarmonyOS document URI can contain /storage/Users/currentUser/.
check_text "personal email or home directory" \
  '[A-Za-z0-9._%+-]+@(qq|163|126|gmail|outlook|foxmail)\.com|[A-Za-z]:[\\/]+Users[\\/]+|(^|[^[:alnum:]_.-])/(home|Users)/[a-z0-9_.-]+/' .

check_text "credential or private key material" \
  "(^|[^[:alnum:]_])(stoken|ltoken(_v2)?|cookie_token(_v2)?|authkey|access_token|refresh_token|api[_-]?key)[\"'[:space:]]*[:=][\"'[:space:]]*[[:alnum:]_+./%=-]{40,}|(^|[^[:alnum:]_])v2_[[:alnum:]_+./=-]{40,}|-----BEGIN ([A-Z0-9]+ )?PRIVATE KEY-----" .

# UIAF names are user-defined. UIGF v4 uses hk4e instead of the older uigf_version.
check_text "user backup or game record export" \
  '"(ui(gf|af|if)_version|hk4e(_ugc)?|stoken|ltoken_v2|cookie_token_v2|account_mid_v2|stuid|ltuid_v2)"[[:space:]]*:|snaphutao-harmonyos-backup' \
  ':(icase)*.json' ':(icase)*.json5' ':(icase)*.jsonl' ':(icase)*.txt'

echo "Git index privacy checks passed."
