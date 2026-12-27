#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
script="$root/scripts/check-tangles"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

with_tg="$work/with-tg"
without_tg="$work/without-tg"
override_dir="$work/override"
mkdir -p "$with_tg" "$without_tg" "$override_dir"

fake_tg="$with_tg/tangleguard"
cat >"$fake_tg" <<EOF
#!/usr/bin/env bash
pwd -P >"$work/cwd"
printf '%s\n' "\$*" >"$work/args"
exit "\${FAKE_EXIT:-0}"
EOF
chmod +x "$fake_tg"
cp "$fake_tg" "$override_dir/custom-tg"

# Minimal PATH containing the tools check-tangles needs, with no tangleguard binary.
for tool in env bash dirname; do
  ln -s "$(command -v "$tool")" "$without_tg/$tool"
done

fail() {
  echo "FAIL: $1" >&2
  exit 1
}

run_tangles() {
  local test_path="$1"
  shift
  rm -f "$work/cwd" "$work/args"
  : >"$work/stderr"
  (cd "$work" && env -u TANGLEGUARD PATH="$test_path" "$script" "$@" 2>"$work/stderr")
}

# Discovers tangleguard on PATH and runs `validate --ci` from the repository root.
run_tangles "$with_tg:$PATH" ||
  fail "expected success when tangleguard is on PATH and exits 0"
[ "$(cat "$work/cwd")" = "$root" ] ||
  fail "expected repo root cwd ($root), got: $(cat "$work/cwd")"
[ "$(cat "$work/args")" = "validate --ci" ] ||
  fail "unexpected arguments: $(cat "$work/args")"

# Forwards extra flags after `validate --ci`.
run_tangles "$with_tg:$PATH" --pretty ||
  fail "expected success when forwarding extra arguments"
[ "$(cat "$work/args")" = "validate --ci --pretty" ] ||
  fail "expected forwarded arguments, got: $(cat "$work/args")"

# Honors explicit TANGLEGUARD override even when tangleguard is absent from PATH.
rm -f "$work/cwd" "$work/args"
(cd "$work" && PATH="$without_tg" TANGLEGUARD="$override_dir/custom-tg" "$script") ||
  fail "expected success when TANGLEGUARD points to an executable"
[ "$(cat "$work/args")" = "validate --ci" ] ||
  fail "unexpected arguments via TANGLEGUARD override: $(cat "$work/args")"

# Fails with tangleguard's exit code when a circular dependency is reported.
status=0
FAKE_EXIT=1 run_tangles "$with_tg:$PATH" || status=$?
[ "$status" -eq 1 ] ||
  fail "expected exit code 1 when tangleguard fails, got: $status"
[ "$(cat "$work/args")" = "validate --ci" ] ||
  fail "expected tangleguard to be invoked on cycle failure, got: $(cat "$work/args")"

# Fails with install instructions on stderr when tangleguard is absent from PATH.
if run_tangles "$without_tg"; then
  fail "expected failure when tangleguard is absent from PATH"
fi
grep -q 'tangleguard.com' "$work/stderr" ||
  fail "expected install URL on stderr, got: $(cat "$work/stderr")"

echo "PASS: tangle check script"
