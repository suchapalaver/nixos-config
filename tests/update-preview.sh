#!/usr/bin/env bash
set -euo pipefail

# Exercise real branch and lockfile handling in a disposable local clone.
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git clone -q --bare --single-branch . "$tmp/origin"
git --git-dir="$tmp/origin" update-ref refs/heads/master HEAD
git clone -qb master "$tmp/origin" "$tmp/repo"
fixture_repo="repo=\"\$TEST_ROOT/repo\""
sed "s|^repo=/etc/nixos$|$fixture_repo|" nixos-update.sh > "$tmp/update"
grep -Fxq "$fixture_repo" "$tmp/update"
export TEST_ROOT="$tmp" PATH="$tmp:$PATH"

cat > "$tmp/nix" <<'MOCK'
#!/usr/bin/env bash
set -eu
echo "$*" >> "$TEST_ROOT/calls"
case "$*" in
  "flake update "*) echo candidate >> flake.lock ;;
  *"build --dry-run "*)
    case "$PLAN" in
      mixed)
        echo 'these 2 derivations will be built:'
        echo '  /nix/store/abc-unit-test-1.2.service.drv'
        echo '  /nix/store/def-terraform-1.17.3.drv'
        ;;
      cached) ;;
      realised) exit 0 ;;
      failure) echo "cache error"; exit 2 ;;
    esac
    echo 'this path will be fetched (327 KiB download, 2.0 MiB unpacked):'
    echo '  /nix/store/abc-pipx-1.16.6'
    ;;
  *"flake check "*) ;;
  *"build --no-link "*) [[ -z "${FAIL_BUILD:-}" ]] ;;
  *"eval --raw "*) echo 1.0 ;;
  *) exit 99 ;;
esac >&2
MOCK
chmod +x "$tmp/nix"
ln -s "$(type -P false)" "$tmp/gh"

run_update() {
  : > "$tmp/calls"
  bash "$tmp/update" "$@" </dev/null > "$tmp/output" 2>&1
}

target="$tmp/repo#nixosConfigurations.nixos-dev.config.system.build.toplevel"
export PLAN=mixed
run_update prepare system --preview
grep -Fxq "  terraform-1.17.3" "$tmp/output"
grep -Fq "327 KiB download" "$tmp/output"
[[ $(wc -l < "$tmp/calls") == 2 ]]
grep -Fxq -- "--option warn-dirty false build --dry-run --no-link --no-write-lock-file $target" "$tmp/calls"

PLAN=cached run_update preview
grep -Fq 'will be fetched' "$tmp/output"
if grep -q 'Versioned' "$tmp/output"; then exit 1; fi
PLAN=realised run_update preview
grep -Fq 'Already realised' "$tmp/output"
run_update validate
grep -Fq 'flake check' "$tmp/calls"
grep -Fxq -- "--option warn-dirty false build --no-link $target" "$tmp/calls"

# A previous preview and validation cannot bypass mandatory publish checks.
if FAIL_BUILD=yes run_update publish; then exit 1; fi
grep -Fq 'build --no-link' "$tmp/calls"
[[ $(git -C "$tmp/repo" status --porcelain) == ' M flake.lock' ]]
run_update cancel

if PLAN=failure run_update prepare brave; then exit 1; fi
grep -Fq 'cache error' "$tmp/output"
[[ $(wc -l < "$tmp/calls") == 2 ]]
echo extra > "$tmp/repo/unrelated"
if run_update cancel; then exit 1; fi
grep -Fxq extra "$tmp/repo/unrelated"
grep -Fxq candidate "$tmp/repo/flake.lock"
rm -- "$tmp/repo/unrelated"
run_update cancel

# A real terminal must allow the operator to pause before validation.
: > "$tmp/calls"
printf '\n' | script -qec "bash '$tmp/update' prepare system" /dev/null > "$tmp/output"
grep -Fq 'Paused before validation' "$tmp/output"
[[ $(wc -l < "$tmp/calls") == 2 ]]
run_update cancel

run_update prepare brave
grep -Fq 'flake update brave-nixpkgs' "$tmp/calls"
grep -Fq 'Validated update' "$tmp/output"
echo 'Update preview tests passed.'
