#!/usr/bin/env bash
# Sets up the organization's repositories that are not set up yet:
#   1. Creates master from develop, or develop from master, when one of them is missing.
#   2. Makes develop the default branch.
#   3. Opens a pull request to develop with the files in repo-files/.
# The summary distinguishes configured, exempt, pending, blocked and failed repositories.
# Process every repository and exit 1 if any setup failed or needs maintainer intervention.
#
# Environment:
#   GH_TOKEN  Token of the noosphere-agent App (contents, pull requests, issues; administration for step 2).
#   ORG       Organization. Default: Noosphaira.
#   REPO      Optional. Only this repository.
#   DRY_RUN   1: report what would change, change nothing.
#   SUMMARY   Optional. File that receives a Markdown report (GITHUB_STEP_SUMMARY in Actions).
set -eo pipefail

ORG="${ORG:-Noosphaira}"
DRY_RUN="${DRY_RUN:-0}"
SUMMARY="${SUMMARY:-/dev/null}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FILES="$ROOT/repo-files"
SETUP_BRANCH="chore/repository-setup"
BOT_NAME="noosphere-agent[bot]"
BOT_EMAIL="348749931+noosphere-agent[bot]@users.noreply.github.com"
SETTINGS_ISSUE="Repository settings need an administrator"

[ -n "$GH_TOKEN" ] || { echo "GH_TOKEN is not set." >&2; exit 1; }
[ -d "$FILES" ] || { echo "repo-files/ not found at $FILES." >&2; exit 1; }

report() {
  printf '%s\n' "$*"
  printf '%s\n' "$*" >> "$SUMMARY"
}

act() {
  if [ "$DRY_RUN" = 1 ]; then
    report "  - would: $1"
    return 1
  fi
  report "  - $1"
}

has_branch() {
  grep -Fxq -- "$1" <<< "$branches"
}

create_branch() {
  local sha
  sha="$(gh api "repos/$ORG/$1/git/ref/heads/$3" --jq .object.sha)"
  gh api "repos/$ORG/$1/git/refs" --method POST -f ref="refs/heads/$2" -f sha="$sha" --silent
}

# One complete, successful tree lookup proves absence. A failed or truncated response proves nothing.
missing_files() {
  gh api "repos/$ORG/$1/git/trees/$2?recursive=1" |
    jq -er --arg files "$paths" '
      if .truncated != false or (.tree | type) != "array" then error("incomplete repository tree")
      else (($files | split("\n")) - [.tree[] | select(.type == "blob") | .path]) | join("\n") end'
}

install_files() {
  local dir=$1 path src dest parent
  while IFS= read -r path; do
    src="$FILES/$path"
    dest="$dir/$path"
    parent="$(dirname "$dest")"
    while [ "$parent" != "$dir" ]; do
      if [ -L "$parent" ] || { [ -e "$parent" ] && [ ! -d "$parent" ]; }; then
        report "  - conflicting parent for $path"
        return 11
      fi
      parent="$(dirname "$parent")"
    done
    if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
      mkdir -p "$(dirname "$dest")"
      cp -P "$src" "$dest"
    elif [ -L "$src" ] && [ -L "$dest" ] && [ "$(readlink "$src")" = "$(readlink "$dest")" ]; then
      continue
    elif [ ! -L "$src" ] && [ ! -L "$dest" ] && [ -f "$dest" ]; then
      if [ "$path" = AGENTS.md ]; then
        if ! awk '/^<!-- BEGIN UNIVERSAL/ {b++; start=NR}
                  /^<!-- END UNIVERSAL -->/ {e++; stop=NR}
                  END {exit !(b==1 && e==1 && start<stop)}' "$dest"; then
          report "  - conflicting AGENTS.md markers, merge the Universal section manually"
          return 11
        fi
        # Preserve every line outside the managed block, including custom Project instructions.
        sed -n '/^<!-- BEGIN UNIVERSAL/,/^<!-- END UNIVERSAL -->/p' "$src" > "$work/universal"
        sed -e "/^<!-- BEGIN UNIVERSAL/r $work/universal" \
            -e '/^<!-- BEGIN UNIVERSAL/,/^<!-- END UNIVERSAL -->/d' "$dest" > "$work/merged"
        cat "$work/merged" > "$dest"
      elif ! cmp -s "$src" "$dest"; then
        report "  - conflicting repository file $path"
        return 11
      fi
    else
      report "  - conflicting repository file $path"
      return 11
    fi
    case "$path" in
      .githooks/pre-commit|.githooks/commit-msg|.githooks/pre-push) chmod +x "$dest" ;;
    esac
    git -C "$dir" add -f -- "$path"
  done <<< "$paths"
}

open_pull_request() {
  local repo="$1" base="$2" body expected existing
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  local -a auth=(-c credential.helper= -c 'credential.helper=!gh auth git-credential')
  git "${auth[@]}" clone -q --depth 1 --branch "$base" "https://github.com/$ORG/$repo.git" "$work/repo"
  git -C "$work/repo" switch -q -c "$SETUP_BRANCH"
  install_files "$work/repo"
  if has_branch "$SETUP_BRANCH"; then
    git -C "$work/repo" "${auth[@]}" fetch -q --depth 1 origin "refs/heads/$SETUP_BRANCH"
    expected="$(git -C "$work/repo" write-tree)"
    existing="$(git -C "$work/repo" rev-parse 'FETCH_HEAD^{tree}')"
    if [ "$existing" != "$expected" ]; then
      report "  - $SETUP_BRANCH diverges from the expected setup. Review it before retrying."
      return 11
    fi
    report "  - resume the matching $SETUP_BRANCH branch"
  elif act "push the missing repository files to $SETUP_BRANCH"; then
    git -C "$work/repo" -c user.name="$BOT_NAME" -c user.email="$BOT_EMAIL" commit -q \
      -m "Add agent rules, git workflow skills and git hooks" \
      -m "Install missing organization files and preserve project instructions."
    git -C "$work/repo" "${auth[@]}" push -q origin "$SETUP_BRANCH"
  fi
  if ! act "open a pull request to develop with repo-files/"; then return 0; fi
  body="$work/body.md"
  cat > "$body" <<'EOF'
## Summary
Add the organization's repository files from `Noosphaira/.github` `repo-files/`:
- `AGENTS.md` with the universal rules and any existing Project section.
- The `git-workflow` and `pr-review-loop` skills in `.agents/skills/` (Codex, Pi), with links to them in `.claude/skills/` (Claude Code).
- The git hooks in `.githooks/`.

## Category
chore

## User review
Opened by the repository setup workflow in `Noosphaira/.github`. Not reviewed yet.

## Verification
- The files are copies of `repo-files/` in `Noosphaira/.github`.
- Check the Project section of `AGENTS.md` and fill any placeholders.
EOF
  gh pr create -R "$ORG/$repo" --base develop --head "$SETUP_BRANCH" \
    --title "Add agent rules, git workflow skills and git hooks" --body-file "$body" > /dev/null
}

open_settings_issue() {
  local repo="$1" missing="$2" body enabled count
  enabled="$(gh api "repos/$ORG/$repo" --jq .has_issues)"
  [ "$enabled" = true ] || return 0
  count="$(gh issue list -R "$ORG/$repo" --state open --search "\"$SETTINGS_ISSUE\" in:title" --json number --jq length)"
  [ "$count" = 0 ] || return 0
  body="The repository setup workflow in \`Noosphaira/.github\` could not change these settings, which require Administration permission. Set them in Settings > General:

$missing"
  gh issue create -R "$ORG/$repo" --title "$SETTINGS_ISSUE" --body "$body" > /dev/null
}

setup_repo() {
  local repo="$1" info default branches absent count base=develop pending=0 blocked=0
  info="$(gh api "repos/$ORG/$repo")"
  if [ "$(jq -r .archived <<< "$info")" = true ]; then
    return 10
  fi
  default="$(jq -er .default_branch <<< "$info")"
  branches="$(gh api "repos/$ORG/$repo/branches?per_page=100" --paginate --jq '.[].name')"
  if ! has_branch master && ! has_branch develop; then
    report "- **$repo**: no develop or master branch (default $default). A maintainer must choose the branch policy."
    return 11
  fi
  if ! has_branch develop; then base=master; fi
  absent="$(missing_files "$repo" "$base")"
  report "- **$repo**"
  if ! has_branch master; then
    if act "create master from develop"; then create_branch "$repo" master develop; else pending=1; fi
  elif ! has_branch develop; then
    if act "create develop from master"; then create_branch "$repo" develop master; else pending=1; fi
  fi

  if [ "$default" != develop ]; then
    if act "set develop as default branch"; then
      if ! gh api "repos/$ORG/$repo" --method PATCH -f default_branch=develop --silent; then
        report "  - could not set develop as the default. Check permissions and the API response."
        open_settings_issue "$repo" "- Default branch: develop"
        blocked=1
      fi
    else
      pending=1
    fi
  fi

  if [ -n "$absent" ]; then
    pending=1
    count="$(gh pr list -R "$ORG/$repo" --base develop --head "$SETUP_BRANCH" --state open --json number --jq length)"
    if ! [[ "$count" =~ ^[0-9]+$ ]]; then
      report "  - invalid pull request lookup"
      return 1
    fi
    if [ "$count" = 0 ]; then
      open_pull_request "$repo" "$base"
    else
      report "  - setup pull request already open"
    fi
  fi
  if [ "$blocked" = 1 ]; then return 11; fi
  if [ "$pending" = 1 ]; then return 12; fi
}

# Exit codes internal to the per-repository subshell: 10 archived, 11 blocked, 12 pending.
report "### Repository setup ($( [ "$DRY_RUN" = 1 ] && echo "dry run" || echo "run" ))"
if [ -n "$REPO" ]; then
  repos="$REPO"
else
  repos="$(gh api --paginate "orgs/$ORG/repos?per_page=100" --jq '.[].name')"
fi
paths="$(cd "$FILES" && find . \( -type f -o -type l \) -printf '%P\n')"
configured="" exempt="" blocked="" pending="" failed=""
for repo in $repos; do
  set +e
  (set -e; setup_repo "$repo")
  status=$?
  set -e
  case "$status" in
    0) configured="$configured $repo" ;;
    10) exempt="$exempt $repo" ;;
    11) blocked="$blocked $repo" ;;
    12) pending="$pending $repo" ;;
    *) failed="$failed $repo" ;;
  esac
done
report "Configured:${configured:- none}"
report "Pending:${pending:- none}"
report "Exempt (archived):${exempt:- none}"
report "Blocked:${blocked:- none}"
report "Failed:${failed:- none}"
if [ -n "$failed$blocked" ]; then exit 1; fi
