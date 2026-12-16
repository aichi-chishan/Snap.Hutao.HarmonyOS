#!/usr/bin/env bash
# Run against a disposable index in the CI runner's temporary directory.
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
sandbox=$(mktemp -d "${RUNNER_TEMP:?Set RUNNER_TEMP to a temporary directory}/hutao-privacy.XXXXXXXX")
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
git init -q "$sandbox"
cd "$sandbox"
cp "$repo/.gitignore" .gitignore
check() { bash "$repo/ci/check-privacy.sh"; }
expect_blocked() {
  local report
  if report=$(check 2>&1); then
    echo "Expected privacy rejection" >&2
    exit 1
  fi
  [[ "$report" == "Privacy check failed: $1."* && "$report" != *fixture-only* ]]
}

for name in 'local/Userdata.db' 'local/temp.sqlite3-wal' 'trace.heapsnapshot' \
  'exports/UIIF_123_456.json' 'exports/uigf_gacha_export.json' 'copy/hutao_backup_123.json' \
  '.env.production' 'key.pem' 'layout-data.json' 'shot_sample.jpeg'; do
  git check-ignore -q --no-index -- "$name"
done

mkdir -p entry/src/main/resources/base/element
printf '{}\n' > entry/src/main/resources/base/element/uigf_interchange.json
printf '{}\n' > entry/src/main/resources/base/element/uiif_interchange.json
printf '%s\n' 'file://docs/storage/Users/currentUser/Download' > sample.cjs
git add -- .gitignore entry sample.cjs
check

# Changing a working file must not hide the indexed value. No real credentials or personal data.
printf 'const path = "%s/%s/fixture-only";\n' '/Users' 'example' > sample.cjs
git add -- sample.cjs
printf 'safe\n' > sample.cjs
expect_blocked 'personal email or home directory'

printf "const stoken = 'fixture-only-%050d';\n" 0 > sample.cjs
git add -- sample.cjs
expect_blocked 'credential or private key material'

printf 'safe\n' > sample.cjs
for field in uiaf_version uigf_version uiif_version hk4e hk4e_ugc; do
  printf '{"%s":"fixture-only"}\n' "$field" > custom-name.json
  git add -- sample.cjs custom-name.json
  expect_blocked 'user backup or game record export'
done

printf '{}\n' > custom-name.json
printf 'fixture-only\n' > fixture-only.db
git add -f -- custom-name.json fixture-only.db
expect_blocked 'tracked files match repository ignore rules'
echo "Privacy check regression cases passed."
