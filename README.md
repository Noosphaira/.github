# .github

Organization repository of Noosphaira. It holds the git rules for every repository in the organization, the checks that enforce them, and the files that each repository gets.

## Branch and pull request model

- `develop` is the integration branch and the default branch. `master` holds released code.
- Every change goes to `develop` through a pull request from a branch named `<category>/<description>`, for example `feature/csv-export`. Categories: `feature`, `bugfix`, `documentation`, `refactor`, `test`, `chore`.
- Pull requests to `develop` are squash-merged. Pull requests to `master` come from `develop` only, need an approval from the team `release-approvers`, and are merged with a merge commit.
- Nobody pushes to, force-pushes or deletes `develop` or `master`.

The full rules for agents and people are in the Universal section of `repo-files/AGENTS.md`.

## Contents

| Path | Contents |
|---|---|
| `pull_request_template.md` | Organization pull request template: Summary, Category, User review, Verification. A repository's own `.github/pull_request_template.md` takes precedence. |
| `.github/workflows/pr-policy.yml` | Policy checks for pull requests to `develop` and `master` in every repository: `branch-name`, `commit-messages`, `pr-size`, `instruction-files`, `gitleaks`, `osv-scanner`, `zizmor`. |
| `.github/workflows/ci.yml`, `scripts/test-hooks.sh` | This repository's own format, lint and test: actionlint, shellcheck, and a test of the git hooks. |
| `rulesets/develop.json`, `rulesets/master.json` | The organization rulesets "develop" and "master". |
| `rulesets/apply.sh` | Creates the rulesets through the API. |
| `rulesets/repository-ci.json` | Repository ruleset "ci": requires the job `format, lint and test` on `develop` and `master`. Create it in a repository after its CI exists: `gh api repos/Noosphaira/<repository>/rulesets --method POST --input rulesets/repository-ci.json`. |
| `repo-files/` | Files that every repository gets, at the paths they have in a repository. The skills are in `.agents/skills/`, which Codex and Pi read; `.claude/skills/` holds a link to each, for Claude Code. |
| `.github/workflows/repository-setup.yml`, `scripts/setup-repos.sh` | Sets up new repositories automatically. See "Set up a repository". |
| `agent/gh-app-token` | Token script for the machines that run coding agents. |
| `AGENTS.md`, `.agents/`, `.claude/`, `.githooks/` | This repository's own copy of the repository files. |

## Enforcement

| Layer | What it enforces |
|---|---|
| Organization rulesets | Pull request required on `develop` and `master`. No force push, no deletion. Merge methods. Resolved review threads. One approval from `release-approvers` on `master`; a new push dismisses it. The `pr-policy` checks, except when a branch is created. Organization admins can bypass the `master` ruleset. |
| `pr-policy` workflow | `branch-name`: branch names, and pull requests to `master` only from `develop`. `commit-messages`: trailers, and subject lines of at most 72 characters in pull requests to `develop`. `pr-size`: 10,000 changed lines without lockfiles (the `size-exception` label allows more). `instruction-files`: no `CLAUDE.md` files. `gitleaks`: no secrets in the pull request's commits. `osv-scanner`: no dependency versions with known vulnerabilities that the base branch does not already have. `zizmor`: security audit of the repository's workflows. |
| Git hooks in `.githooks/` | No commits or pushes to `develop` or `master`, branch names, commit subject length, commit trailers, no `CLAUDE.md` files, no whitespace errors or conflict markers, no staged file over 5 MiB, no secrets (gitleaks on the staged changes). Each clone needs `git config core.hooksPath .githooks`, and the machine needs `gitleaks`. |
| Repository CI (`.github/workflows/ci.yml` in each repository) | The repository's format, lint and test, as the job `format, lint and test`. A repository ruleset on `develop` and `master` requires it. |
| `AGENTS.md` and the skills | The work cycle: user review before push, the review loop, and releases to `master` only when the user asks. |

The rulesets take `pr-policy.yml` from `master` in this repository. A change to the workflow applies after it is released to `master`. This repository is public because a ruleset can use a workflow from a private repository only in private repositories.

## Set up a repository

The `repository-setup` workflow runs every 15 minutes, as the `noosphere-agent` App. For each repository that is not set up yet, it:

1. Creates `master` from `develop`. In a repository that has `master` but no `develop`, it creates `develop` from `master`.
2. Makes `develop` the default branch, if it is not. The App has no Administration permission, so GitHub refuses this step. The workflow then reports it in its run summary and opens the issue "Repository settings need an administrator" in the repository. The rulesets set the merge methods, so the merge settings of the repository are not changed.
3. Opens a pull request from `chore/repository-setup` to `develop` with the files in `repo-files/`.

Review the pull request. Setup installs missing files and replaces only the marked Universal
section of an existing `AGENTS.md`. It preserves project instructions. Conflicting hooks or
skills and ambiguous markers block the proposal. If the branch already exists, setup resumes
the pull request only when its Git tree matches the expected result. A divergent branch needs
manual review. Setup never force-pushes it.

Start new repositories with a README on `develop`. The summary separates configured,
pending, archived (exempt), blocked and failed repositories. An open setup pull request
or a proposed dry-run change counts as pending. A repository without `develop` or `master`
is blocked until a maintainer chooses the branch policy. This includes main-only repositories.
Setup leaves their branches untouched. A denied or incomplete API lookup fails that repository.
Processing continues, with a nonzero exit if any repository is blocked or failed.

Run `bash scripts/test-setup-repos.sh` for offline checks with a local Git fixture and simulated
GitHub responses. Dry runs use the real API and can clone an incomplete repository temporarily
to check the proposed changes. They write nothing to GitHub.

To run the workflow at once: Actions > repository-setup > Run workflow. The inputs are a single repository and a dry run. Locally, with an App token in `GH_TOKEN`: `DRY_RUN=1 scripts/setup-repos.sh`.

Manual setup, the same steps:

1. Create `master` from `develop`, and make `develop` the default branch.
2. On a branch from `develop`, add missing files from `repo-files/`. Keep symlinks, executable hook modes and existing Project instructions. Merge only the marked Universal section in `AGENTS.md`.
3. Fill the Project section of `AGENTS.md`.
4. Open a pull request to `develop`.
5. Add `.github/workflows/ci.yml` with the job `format, lint and test`, then create the repository ruleset from `rulesets/repository-ci.json`.

## Change a rule

1. Change the file in this repository: `repo-files/` for the repository files, `pr-policy.yml` for the checks, `rulesets/` for the rulesets.
2. Merge the change into `develop`, then release it to `master`.
3. For a change in `repo-files/`, update each repository through a pull request. Replace only the Universal section of `AGENTS.md`, between the `BEGIN UNIVERSAL` and `END UNIVERSAL` comments. Keep the Project section.
4. For a change in `rulesets/`, update the live ruleset in the organization settings or through the API.

## Agent machines

Coding agents push and open pull requests as the GitHub App `noosphere-agent`. A pull request author cannot approve their own pull request, so this lets a person approve pull requests to `master`.

1. Copy `agent/gh-app-token` to `~/.local/bin/gh-app-token` and make it executable.
2. Put the App's private key at `~/.config/gh-app/private-key.pem` with mode 600.
3. Create `~/.config/gh-app/config` with `APP_ID`, `INSTALLATION_ID` and `PRIVATE_KEY`.
4. On the dev PC, follow the [native agent setup](https://github.com/Noosphaira/services-and-setups/blob/develop/GitHub/README.md#native-agent-sessions-on-the-dev-pc). Claude Code loads the helper through its session hook. Codex loads it through Bash. Antigravity uses a command hook.
5. In a new agent session, run `gh api /installation/repositories --silent`. A successful exit confirms installation access. The wrapper supplies the token to that command. Keep personal credentials out of agent shells.
