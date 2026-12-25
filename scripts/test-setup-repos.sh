#!/usr/bin/env bash
# No network or App credentials. gh is a fixture and git can use only a local bare repository.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export PATH="$work:$PATH" GH_TOKEN=fixture ORG=fixture REPO=sample
export GIT_ALLOW_PROTOCOL=file GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export REMOTE="$work/repo.git" LOG="$work/calls"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.file://$REMOTE.insteadOf" GIT_CONFIG_VALUE_0="https://github.com/fixture/sample.git"
git init -q --bare -b develop "$REMOTE"
git init -q -b develop "$work/source"
git -C "$work/source" config user.name Fixture
git -C "$work/source" config user.email fixture@example.com
git -C "$work/source" remote add origin "$REMOTE"
cat > "$work/gh" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "$LOG"
case "$1 $2" in
  'api repos/fixture/sample') printf '{"default_branch":"%s","archived":%s,"size":12}\n' "${DEFAULT:-develop}" "${ARCHIVED:-false}" ;;
  'api repos/fixture/sample/branches?per_page=100')
    if [[ "${DEFAULT:-}" == main ]]; then echo main; else
      git --git-dir="$REMOTE" for-each-ref --format='%(refname:strip=2)' refs/heads/
    fi ;;
  'api repos/fixture/sample/git/trees/develop?recursive=1')
    if [[ "${DENIED:-}" == 1 ]]; then echo 'HTTP 403' >&2; exit 1; fi
    if [[ "${TRUNCATED:-}" == 1 ]]; then echo '{"truncated":true,"tree":[]}'; exit 0; fi
    git --git-dir="$REMOTE" ls-tree -r --name-only develop |
      jq -Rn '{truncated:false,tree:[inputs|{path:.,type:"blob"}]}'
    ;;
  'pr list') echo "${OPEN:-0}" ;;
  'pr create') [[ "${INTERRUPT:-}" != 1 ]] ;;
  *) echo "Unexpected command: $*" >&2; exit 1 ;;
esac
FAKE
chmod +x "$work/gh"

check() {
  local expected=$1 text=$2 status=0
  shift 2
  : > "$LOG"
  env "$@" bash "$root/scripts/setup-repos.sh" > "$work/out" 2>&1 || status=$?
  if [[ "$status" != "$expected" ]] || ! grep -Fq "$text" "$work/out"; then
    cat "$work/out" "$LOG" >&2
    exit 1
  fi
  echo "ok $text"
}

check 0 'Exempt (archived): sample' ARCHIVED=true
check 1 'Blocked: sample' DEFAULT=main
if grep -Eq 'PATCH|POST|pr create' "$LOG"; then exit 1; fi
cp -R "$root/repo-files/." "$work/source/"
rm "$work/source/.githooks/lib/common.sh"
sed -i 's/^## Universal rules$/## Older rules/' "$work/source/AGENTS.md"
sed -i '/^## Project$/,$d' "$work/source/AGENTS.md"
printf '## Project\nCustom instructions for this project.\n' >> "$work/source/AGENTS.md"
git -C "$work/source" add -A
git -C "$work/source" commit -qm "Partial installation"
git -C "$work/source" push -q origin develop develop:master
check 1 'Failed: sample' TRUNCATED=1
check 1 'Failed: sample' DENIED=1
if grep -q 'pr create' "$LOG"; then exit 1; fi

branch=refs/heads/chore/repository-setup
check 0 'Pending: sample' DRY_RUN=1
if git --git-dir="$REMOTE" show-ref --verify --quiet "$branch"; then exit 1; fi
check 1 'Failed: sample' INTERRUPT=1
git --git-dir="$REMOTE" show "$branch:AGENTS.md" > "$work/actual"
sed 's/^## Older rules$/## Universal rules/' "$work/source/AGENTS.md" | cmp - "$work/actual"
git --git-dir="$REMOTE" cat-file -e "$branch:.githooks/lib/common.sh"
old="$(git --git-dir="$REMOTE" rev-parse "$branch")"
check 0 'resume'
grep -q 'pr create' "$LOG"
test "$(git --git-dir="$REMOTE" rev-parse "$branch")" = "$old"
check 0 'Pending: sample' OPEN=1
if grep -q 'pr create' "$LOG"; then exit 1; fi

echo change > "$work/source/other"
git -C "$work/source" add other
git -C "$work/source" commit -qm "Another change"
git -C "$work/source" push -q origin develop
check 1 'diverges'
if grep -q 'pr create' "$LOG"; then exit 1; fi
test "$(git --git-dir="$REMOTE" rev-parse "$branch")" = "$old"
echo conflict > "$work/source/.githooks/pre-push"
git -C "$work/source" add -A
git -C "$work/source" commit -qm "Custom hook"
git -C "$work/source" push -q origin develop
check 1 'conflicting'
git -C "$work/source" checkout HEAD~1 -- .githooks/pre-push
cp "$root/repo-files/.githooks/lib/common.sh" "$work/source/.githooks/lib/"
git -C "$work/source" add -A
git -C "$work/source" commit -qm "Complete setup"
git -C "$work/source" push -q origin develop
check 0 'Configured: sample'
