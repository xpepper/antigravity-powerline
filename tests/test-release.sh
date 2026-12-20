#!/usr/bin/env bash
# Tests for scripts/release.sh using mock binaries for git, gh, cargo, dist, curl.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
release_script="$root/scripts/release.sh"

test_dir="$(mktemp -d)"
bin_dir="$test_dir/bin"
no_dist_bin_dir="$test_dir/bin-no-dist"
work_dir="$test_dir/repo"
mkdir -p "$bin_dir" "$no_dist_bin_dir" "$work_dir"

error_file="$test_dir/error.log"
output_file="$test_dir/output.log"
git_log="$test_dir/git.log"
git_pulled_file="$test_dir/git.pulled"
gh_log="$test_dir/gh.log"
cargo_log="$test_dir/cargo.log"
dist_log="$test_dir/dist.log"
curl_log="$test_dir/curl.log"

trap 'rm -rf "$test_dir"' EXIT

# Mock git
cat >"$bin_dir/git" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${MOCK_GIT_LOG}"
case "${1:-}" in
  status)
    if [ "${MOCK_GIT_DIRTY:-0}" = "1" ]; then
      echo "M Cargo.toml"
    fi
    exit 0
    ;;
  branch)
    echo "${MOCK_GIT_BRANCH:-main}"
    exit 0
    ;;
  pull)
    if [ "${MOCK_GIT_PULL_EXIT:-0}" -ne 0 ]; then
      exit "${MOCK_GIT_PULL_EXIT}"
    fi
    if [ -n "${MOCK_GIT_PULL_VERSION:-}" ]; then
      cat >Cargo.toml <<CARGO
[package]
name = "antigravity-powerline"
version = "${MOCK_GIT_PULL_VERSION}"
CARGO
    fi
    if [ -n "${MOCK_GIT_PULLED_FILE:-}" ]; then
      : >"${MOCK_GIT_PULLED_FILE}"
    fi
    exit 0
    ;;
  rev-parse)
    if [ "${MOCK_GIT_TAG_EXISTS:-0}" = "1" ]; then
      exit 0
    fi
    if [ -n "${MOCK_GIT_EXISTING_TAG:-}" ]; then
      for arg in "$@"; do
        if [ "$arg" = "refs/tags/${MOCK_GIT_EXISTING_TAG}" ]; then
          exit 0
        fi
      done
    fi
    exit 1
    ;;
  log)
    head_only=0
    for arg in "$@"; do
      case "$arg" in
        -1|-n1) head_only=1 ;;
      esac
    done
    if [ "$head_only" = "0" ] && [ -n "${MOCK_GIT_LOG_HISTORY+x}" ]; then
      printf '%s\n' "$MOCK_GIT_LOG_HISTORY"
    elif [ -n "${MOCK_GIT_PULL_HEAD_MSG:-}" ] && [ -n "${MOCK_GIT_PULLED_FILE:-}" ] && [ -f "${MOCK_GIT_PULLED_FILE}" ]; then
      printf '%s\n' "$MOCK_GIT_PULL_HEAD_MSG"
    else
      printf '%s\n' "${MOCK_GIT_HEAD_MSG:-chore(release): bump version to 0.8.0}"
    fi
    exit 0
    ;;
  checkout|add|commit|push|tag)
    exit "${MOCK_GIT_EXIT:-0}"
    ;;
  *)
    exit 0
    ;;
esac
EOF
chmod +x "$bin_dir/git"

# Mock gh
cat >"$bin_dir/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${MOCK_GH_LOG}"
case "${1:-}" in
  pr)
    exit "${MOCK_GH_PR_EXIT:-0}"
    ;;
  run)
    case "${2:-}" in
      list)
        if [ -n "${MOCK_GH_RUN_ID:-}" ]; then
          echo "$MOCK_GH_RUN_ID"
        fi
        exit 0
        ;;
      watch)
        exit "${MOCK_GH_WATCH_EXIT:-0}"
        ;;
    esac
    ;;
  api)
    echo "${MOCK_GH_API_NOTES:-Whats Changed notes}"
    exit 0
    ;;
  release)
    case "${2:-}" in
      view)
        echo "${MOCK_GH_RELEASE_BODY:-Existing release body}"
        exit 0
        ;;
      edit)
        exit "${MOCK_GH_RELEASE_EDIT_EXIT:-0}"
        ;;
    esac
    ;;
esac
exit 0
EOF
chmod +x "$bin_dir/gh"

# Mock cargo
cat >"$bin_dir/cargo" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${MOCK_CARGO_LOG}"
exit "${MOCK_CARGO_EXIT:-0}"
EOF
chmod +x "$bin_dir/cargo"

# Mock dist
cat >"$bin_dir/dist" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${MOCK_DIST_LOG}"
case "${1:-}" in
  --version)
    if [ -n "${MOCK_DIST_VERSION_STDERR:-}" ]; then
      echo "$MOCK_DIST_VERSION_STDERR" >&2
    fi
    if [ "${MOCK_DIST_VERSION_EXIT:-0}" -ne 0 ]; then
      exit "${MOCK_DIST_VERSION_EXIT}"
    fi
    echo "${MOCK_DIST_VERSION:-cargo-dist 0.34.0}"
    exit 0
    ;;
  *)
    exit "${MOCK_DIST_EXIT:-0}"
    ;;
esac
EOF
chmod +x "$bin_dir/dist"

# Mock curl
cat >"$bin_dir/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${MOCK_CURL_LOG}"
exit "${MOCK_CURL_EXIT:-0}"
EOF
chmod +x "$bin_dir/curl"

# Mock sleep (instant return to avoid waiting 60s in polling tests)
cat >"$bin_dir/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$bin_dir/sleep"

# Directory with all mock binaries except dist, for missing-dist tests
for tool in git gh cargo curl sleep; do
  ln -s "$bin_dir/$tool" "$no_dist_bin_dir/$tool"
done

reset_env() {
  export PATH="$bin_dir:$PATH"
  export MOCK_GIT_LOG="$git_log"
  export MOCK_GH_LOG="$gh_log"
  export MOCK_CARGO_LOG="$cargo_log"
  export MOCK_DIST_LOG="$dist_log"
  export MOCK_CURL_LOG="$curl_log"

  export MOCK_GIT_DIRTY=0
  export MOCK_GIT_BRANCH="main"
  export MOCK_GIT_PULL_EXIT=0
  export MOCK_GIT_PULL_VERSION=""
  export MOCK_GIT_PULL_HEAD_MSG=""
  export MOCK_GIT_PULLED_FILE="$git_pulled_file"
  export MOCK_GIT_TAG_EXISTS=0
  export MOCK_GIT_EXISTING_TAG=""
  export MOCK_GIT_HEAD_MSG="chore(release): bump version to 0.8.0"
  unset MOCK_GIT_LOG_HISTORY
  export MOCK_GIT_EXIT=0
  rm -f "$git_pulled_file"

  export MOCK_GH_PR_EXIT=0
  export MOCK_GH_RUN_ID="12345"
  export MOCK_GH_WATCH_EXIT=0
  export MOCK_GH_API_NOTES="What's Changed notes"
  export MOCK_GH_RELEASE_BODY="Existing release body"
  export MOCK_GH_RELEASE_EDIT_EXIT=0

  export MOCK_CARGO_EXIT=0
  export MOCK_DIST_EXIT=0
  export MOCK_DIST_VERSION="cargo-dist 0.34.0"
  export MOCK_DIST_VERSION_EXIT=0
  export MOCK_DIST_VERSION_STDERR=""
  export MOCK_CURL_EXIT=0

  : >"$git_log"
  : >"$gh_log"
  : >"$cargo_log"
  : >"$dist_log"
  : >"$curl_log"
  : >"$error_file"
  : >"$output_file"

  cat >"$work_dir/Cargo.toml" <<'EOF'
[package]
name = "antigravity-powerline"
version = "0.7.0"
EOF
  : >"$work_dir/Cargo.lock"
  cat >"$work_dir/dist-workspace.toml" <<'EOF'
[dist]
cargo-dist-version = "0.34.0"
EOF
}

assert_no_pull() {
  if grep -Fq "pull" "$git_log"; then
    echo "Unexpected pull in git log" >&2
    exit 1
  fi
}

assert_no_prepare_mutations() {
  grep -Fq 'version = "0.7.0"' "$work_dir/Cargo.toml"
  assert_no_pull
  if grep -Fq "checkout" "$git_log"; then echo "Unexpected checkout in git log" >&2; exit 1; fi
  if grep -Fq "commit" "$git_log"; then echo "Unexpected commit in git log" >&2; exit 1; fi
  if grep -Fq "push" "$git_log"; then echo "Unexpected push in git log" >&2; exit 1; fi
  if [ -s "$cargo_log" ]; then echo "Unexpected cargo invocation: $(cat "$cargo_log")" >&2; exit 1; fi
  if grep -Fq "plan" "$dist_log"; then echo "Unexpected dist plan invocation" >&2; exit 1; fi
  if [ -s "$gh_log" ]; then echo "Unexpected gh invocation: $(cat "$gh_log")" >&2; exit 1; fi
}

assert_prepare_fails() {
  local label="$1"
  shift
  if (cd "$work_dir" && "$release_script" "$@" >"$output_file" 2>"$error_file"); then
    echo "Expected $label to fail" >&2
    exit 1
  fi
  assert_no_prepare_mutations
}

setup_post_bump_history() {
  local bump_subject="$1"
  reset_env
  export MOCK_GIT_HEAD_MSG="fix(release): follow-up fix after bump"
  export MOCK_GIT_LOG_HISTORY="${MOCK_GIT_HEAD_MSG}"$'\n'"${bump_subject}"$'\n'"feat: earlier commit"
}

setup_behind_main() {
  reset_env
  export MOCK_GIT_HEAD_MSG="feat: prior commit on main"
  export MOCK_GIT_EXISTING_TAG="v0.7.0"
  export MOCK_GIT_PULL_VERSION="0.8.0"
  export MOCK_GIT_PULL_HEAD_MSG="chore(release): bump version to 0.8.0"
}

assert_no_tag_created() {
  if grep -Fq "tag -a" "$git_log"; then
    echo "Unexpected tag in git log" >&2
    exit 1
  fi
}

# --- Test: Invalid subcommand ---
reset_env
if (cd "$work_dir" && "$release_script" unknown_subcmd >"$output_file" 2>"$error_file"); then
  echo "Expected unknown subcommand to fail" >&2
  exit 1
fi
grep -Fq "usage: " "$error_file"
grep -Fq -- "--allow-commits-after-bump" "$error_file"

# --- Test prepare: usage / invalid version ---
reset_env
if (cd "$work_dir" && "$release_script" prepare not-a-version >"$output_file" 2>"$error_file"); then
  echo "Expected invalid version format to fail" >&2
  exit 1
fi
grep -Fq "usage: " "$error_file"

# --- Test prepare: dirty working tree ---
reset_env
export MOCK_GIT_DIRTY=1
if (cd "$work_dir" && "$release_script" prepare 0.8.0 >"$output_file" 2>"$error_file"); then
  echo "Expected dirty working tree in prepare to fail" >&2
  exit 1
fi
grep -Fq "working tree is not clean" "$error_file"

# --- Test prepare: wrong branch ---
reset_env
export MOCK_GIT_BRANCH="feat/something"
if (cd "$work_dir" && "$release_script" prepare 0.8.0 >"$output_file" 2>"$error_file"); then
  echo "Expected non-main branch in prepare to fail" >&2
  exit 1
fi
grep -Fq "run from the main branch" "$error_file"

# --- Test prepare: version already at target ---
reset_env
if (cd "$work_dir" && "$release_script" prepare 0.7.0 >"$output_file" 2>"$error_file"); then
  echo "Expected already-at-version in prepare to fail" >&2
  exit 1
fi
grep -Fq "Cargo.toml is already at 0.7.0" "$error_file"

# --- Test prepare: tag already exists ---
reset_env
export MOCK_GIT_TAG_EXISTS=1
if (cd "$work_dir" && "$release_script" prepare 0.8.0 >"$output_file" 2>"$error_file"); then
  echo "Expected existing tag in prepare to fail" >&2
  exit 1
fi
grep -Fq "tag v0.8.0 already exists" "$error_file"

# --- Test prepare: dist version mismatch fails before any mutation (normal and --dry-run) ---
for mode in "" "--dry-run"; do
  reset_env
  export MOCK_DIST_VERSION="cargo-dist 0.35.0"
  assert_prepare_fails "mismatched dist version (${mode:-normal})" ${mode:+"$mode"} prepare 0.8.0
  grep -Fq "0.35.0" "$error_file"
  grep -Fq "0.34.0" "$error_file"
  grep -Fq "mise install" "$error_file"
  if [ -n "$mode" ] && [ -s "$output_file" ]; then
    echo "Expected no dry-run plan output on dist mismatch" >&2
    exit 1
  fi
done

# --- Test prepare: dist X.Y.Z format (without cargo- prefix) and stderr warnings ---
reset_env
export MOCK_DIST_VERSION="dist 0.34.0"
export MOCK_DIST_VERSION_STDERR="warning: shim notice 9.9.9"
(cd "$work_dir" && "$release_script" --dry-run prepare 0.8.0 >"$output_file" 2>"$error_file")
grep -Fq "dist plan >/dev/null" "$output_file"

# --- Test prepare: missing dist binary fails cleanly in normal and --dry-run modes ---
for mode in "" "--dry-run"; do
  reset_env
  (PATH="$no_dist_bin_dir:/usr/bin:/bin" assert_prepare_fails "missing dist (${mode:-normal})" ${mode:+"$mode"} prepare 0.8.0)
  grep -Fq "0.34.0" "$error_file"
  grep -Fq "mise install" "$error_file"
done

# --- Test prepare: unparseable or failing dist --version fails before any mutation ---
reset_env
export MOCK_DIST_VERSION="dist unknown"
assert_prepare_fails "unparseable dist --version" prepare 0.8.0
grep -Fq "0.34.0" "$error_file"

reset_env
export MOCK_DIST_VERSION_EXIT=1
assert_prepare_fails "failing dist --version" prepare 0.8.0
grep -Fq "0.34.0" "$error_file"
grep -Fq "mise install" "$error_file"

# --- Test prepare: missing dist-workspace.toml or pin fails before any mutation ---
reset_env
rm -f "$work_dir/dist-workspace.toml"
assert_prepare_fails "missing dist-workspace.toml" prepare 0.8.0
grep -Fq "dist-workspace.toml" "$error_file"

reset_env
echo '[dist]' >"$work_dir/dist-workspace.toml"
assert_prepare_fails "missing cargo-dist-version" prepare 0.8.0
grep -Fq "cargo-dist-version" "$error_file"

# --- Test tag: does not require dist ---
reset_env
export MOCK_GIT_HEAD_MSG="chore(release): bump version to 0.7.0"
(cd "$work_dir" && PATH="$no_dist_bin_dir:/usr/bin:/bin" "$release_script" tag >"$output_file" 2>"$error_file")
grep -Fq "Released v0.7.0" "$output_file"

# --- Test prepare: happy path ---
reset_env
(cd "$work_dir" && "$release_script" prepare 0.8.0 >"$output_file" 2>"$error_file")

grep -Fq 'version = "0.8.0"' "$work_dir/Cargo.toml"
grep -Fq "pull --ff-only" "$git_log"
grep -Fq "checkout -b chore/release-0.8.0" "$git_log"
grep -Fq "add Cargo.toml Cargo.lock" "$git_log"
grep -Fq "commit -m chore(release): bump version to 0.8.0" "$git_log"
grep -Fq "push -u origin chore/release-0.8.0" "$git_log"
grep -Fq "build --quiet" "$cargo_log"
grep -Fq "fmt --all --check" "$cargo_log"
grep -Fq "clippy --all-targets -- -D warnings" "$cargo_log"
grep -Fq "test" "$cargo_log"
grep -Fq "build --release" "$cargo_log"
grep -Fq "publish --dry-run" "$cargo_log"
grep -Fq "plan" "$dist_log"
grep -Fq "pr create --base main" "$gh_log"

# --- Test tag: dirty working tree ---
reset_env
export MOCK_GIT_DIRTY=1
if (cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file"); then
  echo "Expected dirty working tree in tag to fail" >&2
  exit 1
fi
grep -Fq "working tree is not clean" "$error_file"
assert_no_pull

# --- Test tag: wrong branch ---
reset_env
export MOCK_GIT_BRANCH="feat/something"
if (cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file"); then
  echo "Expected non-main branch in tag to fail" >&2
  exit 1
fi
grep -Fq "run from the main branch" "$error_file"
assert_no_pull

# --- Test tag: pull failure aborts before validating or tagging ---
reset_env
export MOCK_GIT_PULL_EXIT=1
export MOCK_GIT_HEAD_MSG="feat: prior commit on main"
if (cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file"); then
  echo "Expected pull failure in tag to fail" >&2
  exit 1
fi
grep -Fq "pull --ff-only" "$git_log"
if grep -Fq "HEAD is not the version bump commit" "$error_file"; then
  echo "Unexpected bump validation after failed pull" >&2
  exit 1
fi
assert_no_tag_created

# --- Test tag: tag already exists ---
reset_env
export MOCK_GIT_TAG_EXISTS=1
if (cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file"); then
  echo "Expected existing tag in tag to fail" >&2
  exit 1
fi
grep -Fq "tag v0.7.0 already exists" "$error_file"

# --- Test tag: wrong commit message ---
setup_post_bump_history "chore(release): bump version to 0.7.0"
if (cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file"); then
  echo "Expected wrong commit message in tag to fail" >&2
  exit 1
fi
grep -Fq "HEAD is not the version bump commit for 0.7.0" "$error_file"
grep -Fq -- "--allow-commits-after-bump" "$error_file"

# --- Test tag: HEAD bump commit check matches exact version ---
for non_matching_bump in \
  "chore(release): bump version to 0.7.01" \
  "chore(release): bump version to 0.7.0-rc.1" \
  "chore(release): bump version to 0a7.0"; do
  reset_env
  export MOCK_GIT_HEAD_MSG="$non_matching_bump"
  if (cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file"); then
    echo "Expected '$non_matching_bump' not to satisfy 0.7.0 bump check" >&2
    exit 1
  fi
  grep -Fq "HEAD is not the version bump commit for 0.7.0" "$error_file"
  assert_no_tag_created
done

# --- Test tag: workflow run timeout ---
reset_env
export MOCK_GIT_HEAD_MSG="chore(release): bump version to 0.7.0"
export MOCK_GH_RUN_ID=""
if (cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file"); then
  echo "Expected missing run id to fail" >&2
  exit 1
fi
grep -Fq "release run for v0.7.0 did not start" "$error_file"

# --- Test tag: workflow watch failure ---
reset_env
export MOCK_GIT_HEAD_MSG="chore(release): bump version to 0.7.0"
export MOCK_GH_WATCH_EXIT=1
if (cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file"); then
  echo "Expected watch failure to fail" >&2
  exit 1
fi
grep -Fq "release run failed" "$error_file"

# --- Test tag: crates.io verification failure ---
reset_env
export MOCK_GIT_HEAD_MSG="chore(release): bump version to 0.7.0"
export MOCK_CURL_EXIT=1
if (cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file"); then
  echo "Expected curl crates.io failure to fail" >&2
  exit 1
fi
grep -Fq "0.7.0 is not on crates.io" "$error_file"

# --- Test tag: happy path ---
reset_env
export MOCK_GIT_HEAD_MSG="chore(release): bump version to 0.7.0"
(cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file")

grep -Fq "pull --ff-only" "$git_log"
grep -Fq "tag -a v0.7.0 -m v0.7.0" "$git_log"
grep -Fq "push origin v0.7.0" "$git_log"
grep -Fq "run list --workflow=release.yml --branch v0.7.0" "$gh_log"
grep -Fq "run watch 12345 --exit-status" "$gh_log"
grep -Fq "https://crates.io/api/v1/crates/antigravity-powerline/0.7.0" "$curl_log"
grep -Fq "api repos/xpepper/antigravity-powerline/releases/generate-notes -f tag_name=v0.7.0" "$gh_log"
grep -Fq "release view v0.7.0" "$gh_log"
grep -Fq "release edit v0.7.0 --notes Existing release body" "$gh_log"
grep -Fq "Released v0.7.0" "$output_file"

# --- Test tag: pulls main before reading Cargo.toml and checking bump commit ---
setup_behind_main
(cd "$work_dir" && "$release_script" tag >"$output_file" 2>"$error_file")

grep -Fq "pull --ff-only" "$git_log"
grep -Fq "tag -a v0.8.0 -m v0.8.0" "$git_log"
grep -Fq "push origin v0.8.0" "$git_log"
grep -Fq "https://crates.io/api/v1/crates/antigravity-powerline/0.8.0" "$curl_log"
grep -Fq "Released v0.8.0" "$output_file"

# --- Test prepare: --dry-run prints planned commands and leaves state untouched ---
reset_env
(cd "$work_dir" && "$release_script" --dry-run prepare 0.8.0 >"$output_file" 2>"$error_file")
grep -Fq "git pull --ff-only" "$output_file"
grep -Fq "git checkout -b chore/release-0.8.0" "$output_file"
grep -Fq 'VERSION="0.8.0" perl -0pi -e' "$output_file"
grep -Fq "cargo build --quiet" "$output_file"
grep -Fq "cargo fmt --all --check" "$output_file"
grep -Fq "cargo clippy --all-targets -- -D warnings" "$output_file"
grep -Fq "cargo test" "$output_file"
grep -Fq "cargo build --release" "$output_file"
grep -Fq "dist plan >/dev/null" "$output_file"
grep -Fq "git add Cargo.toml Cargo.lock" "$output_file"
grep -Fq 'git commit -m "chore(release): bump version to 0.8.0"' "$output_file"
grep -Fq "cargo publish --dry-run" "$output_file"
grep -Fq "git push -u origin chore/release-0.8.0" "$output_file"
grep -Fq "gh pr create --base main" "$output_file"
grep -Fq 'version = "0.7.0"' "$work_dir/Cargo.toml"
if grep -Fq "checkout" "$git_log"; then echo "Unexpected checkout in git log" >&2; exit 1; fi
if grep -Fq "commit" "$git_log"; then echo "Unexpected commit in git log" >&2; exit 1; fi
if grep -Fq "push" "$git_log"; then echo "Unexpected push in git log" >&2; exit 1; fi
if grep -Fq "pr" "$gh_log"; then echo "Unexpected pr in gh log" >&2; exit 1; fi

# --- Test prepare: --dry-run flag variations (-n, trailing, etc.) ---
reset_env
(cd "$work_dir" && "$release_script" prepare 0.8.0 --dry-run >"$output_file" 2>"$error_file")
grep -Fq "git checkout -b chore/release-0.8.0" "$output_file"

reset_env
(cd "$work_dir" && "$release_script" -n prepare 0.8.0 >"$output_file" 2>"$error_file")
grep -Fq "git checkout -b chore/release-0.8.0" "$output_file"

# --- Test prepare: DRY_RUN=1 environment variable ---
reset_env
(cd "$work_dir" && DRY_RUN=1 "$release_script" prepare 0.8.0 >"$output_file" 2>"$error_file")
grep -Fq "git checkout -b chore/release-0.8.0" "$output_file"
if grep -Fq "checkout" "$git_log"; then echo "Unexpected checkout in git log" >&2; exit 1; fi

# --- Test prepare: --dry-run warns on dirty tree and non-main branch without failing ---
reset_env
export MOCK_GIT_DIRTY=1
export MOCK_GIT_BRANCH="feat/something"
(cd "$work_dir" && "$release_script" --dry-run prepare 0.8.0 >"$output_file" 2>"$error_file")
grep -Fq "warning: working tree is not clean (dry-run)" "$error_file"
grep -Fq "warning: not on main branch (dry-run)" "$error_file"
grep -Fq "git checkout -b chore/release-0.8.0" "$output_file"

# --- Test tag: --dry-run prints planned commands and does not tag or push ---
reset_env
export MOCK_GIT_HEAD_MSG="chore(release): bump version to 0.7.0"
(cd "$work_dir" && "$release_script" --dry-run tag >"$output_file" 2>"$error_file")
grep -Fq "git pull --ff-only" "$output_file"
grep -Fq "git tag -a v0.7.0 -m v0.7.0" "$output_file"
grep -Fq "git push origin v0.7.0" "$output_file"
grep -Fq "gh run list" "$output_file"
grep -Fq "gh run watch" "$output_file"
grep -Fq "https://crates.io/api/v1/crates/antigravity-powerline/0.7.0" "$output_file"
grep -Fq "gh api repos/xpepper/antigravity-powerline/releases/generate-notes" "$output_file"
grep -Fq "gh release view v0.7.0" "$output_file"
grep -Fq "gh release edit v0.7.0" "$output_file"
assert_no_pull
if grep -Fq "tag -a" "$git_log"; then echo "Unexpected tag in git log" >&2; exit 1; fi
if grep -Fq "push origin" "$git_log"; then echo "Unexpected push in git log" >&2; exit 1; fi
if grep -Fq "release edit" "$gh_log"; then echo "Unexpected release edit in gh log" >&2; exit 1; fi
if grep -Fq "antigravity-powerline" "$curl_log"; then echo "Unexpected curl in curl log" >&2; exit 1; fi

# --- Test tag: --dry-run does not pull when local main is behind ---
setup_behind_main
(cd "$work_dir" && "$release_script" --dry-run tag >"$output_file" 2>"$error_file")
assert_no_pull
grep -Fq 'version = "0.7.0"' "$work_dir/Cargo.toml"
grep -Fq "warning: tag v0.7.0 already exists (dry-run)" "$error_file"
grep -Fq "warning: HEAD is not the version bump commit for 0.7.0 (dry-run)" "$error_file"
grep -Fq "git pull --ff-only" "$output_file"
grep -Fq "git tag -a v0.7.0 -m v0.7.0" "$output_file"
assert_no_tag_created

# --- Test tag: --dry-run warns when HEAD is not bump commit without failing ---
reset_env
export MOCK_GIT_HEAD_MSG="feat: unrelated"
(cd "$work_dir" && "$release_script" --dry-run tag >"$output_file" 2>"$error_file")
grep -Fq "warning: HEAD is not the version bump commit for 0.7.0 (dry-run)" "$error_file"
grep -Fq -- "--allow-commits-after-bump" "$error_file"
grep -Fq "git tag -a v0.7.0 -m v0.7.0" "$output_file"

# --- Test tag: --allow-commits-after-bump succeeds when bump commit is in history ---
setup_post_bump_history "chore(release): bump version to 0.7.0 (#165)"
(cd "$work_dir" && "$release_script" --allow-commits-after-bump tag >"$output_file" 2>"$error_file")
grep -Fq "tag -a v0.7.0 -m v0.7.0" "$git_log"
grep -Fq "push origin v0.7.0" "$git_log"
grep -Fq "Released v0.7.0" "$output_file"
if [ -s "$error_file" ]; then
  echo "Unexpected stderr on --allow-commits-after-bump happy path: $(cat "$error_file")" >&2
  exit 1
fi

# --- Test tag: --allow-commits-after-bump accepted after subcommand ---
setup_post_bump_history "chore(release): bump version to 0.7.0"
(cd "$work_dir" && "$release_script" tag --allow-commits-after-bump >"$output_file" 2>"$error_file")
grep -Fq "Released v0.7.0" "$output_file"

# --- Test tag: --allow-commits-after-bump fails when version bump is absent from history ---
for non_matching_bump in \
  "chore(release): bump version to 0.6.0" \
  "chore(release): bump version to 0.7.01" \
  "chore(release): bump version to 0.7.0-rc.1" \
  "chore(release): bump version to 0a7.0"; do
  setup_post_bump_history "$non_matching_bump"
  if (cd "$work_dir" && "$release_script" --allow-commits-after-bump tag >"$output_file" 2>"$error_file"); then
    echo "Expected '$non_matching_bump' not to satisfy 0.7.0 bump check" >&2
    exit 1
  fi
  grep -Fq "no version bump commit for 0.7.0 found in history" "$error_file"
  assert_no_tag_created
done

# --- Test tag: --allow-commits-after-bump with --dry-run warns when bump is absent from history ---
setup_post_bump_history "chore(release): bump version to 0.6.0"
(cd "$work_dir" && "$release_script" --dry-run --allow-commits-after-bump tag >"$output_file" 2>"$error_file")
grep -Fq "warning: no version bump commit for 0.7.0 found in history (dry-run)" "$error_file"
grep -Fq "git tag -a v0.7.0 -m v0.7.0" "$output_file"
assert_no_tag_created

# --- Test tag: --allow-commits-after-bump works with --dry-run / -n in any flag order ---
for order in \
  "--dry-run --allow-commits-after-bump tag" \
  "--allow-commits-after-bump --dry-run tag" \
  "tag --dry-run --allow-commits-after-bump" \
  "tag --allow-commits-after-bump --dry-run" \
  "-n --allow-commits-after-bump tag"; do
  setup_post_bump_history "chore(release): bump version to 0.7.0"
  read -r -a cli_args <<<"$order"
  (cd "$work_dir" && "$release_script" "${cli_args[@]}" >"$output_file" 2>"$error_file")
  grep -Fq "git tag -a v0.7.0 -m v0.7.0" "$output_file"
  if [ -s "$error_file" ]; then
    echo "Unexpected stderr for '$order': $(cat "$error_file")" >&2
    exit 1
  fi
  assert_no_tag_created
done

# --- Test prepare: rejects --allow-commits-after-bump before any mutation ---
reset_env
assert_prepare_fails "--allow-commits-after-bump on prepare" --allow-commits-after-bump prepare 0.8.0
grep -Fq -- "--allow-commits-after-bump" "$error_file"

echo "All release script tests passed!"
