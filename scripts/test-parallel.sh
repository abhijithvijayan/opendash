#!/usr/bin/env bash

# Run local test shards with each shard limited to a share of the available
# CPUs. Set OPENDASH_TEST_SHARDS=4 to match GitHub Actions.
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"
cd "$repo_root" || exit 1

cpu_count="$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '1')"
if ! [[ "$cpu_count" =~ ^[1-9][0-9]*$ ]]; then
  cpu_count=1
fi

default_shards=2
if (( cpu_count < default_shards )); then
  default_shards="$cpu_count"
fi

shards="${OPENDASH_TEST_SHARDS:-$default_shards}"
if ! [[ "$shards" =~ ^[1-9][0-9]*$ ]]; then
  printf 'OPENDASH_TEST_SHARDS must be a positive integer.\n' >&2
  exit 2
fi

default_concurrency=$(((cpu_count + shards - 1) / shards))
if (( default_concurrency < 1 )); then
  default_concurrency=1
fi
concurrency="${OPENDASH_TEST_CONCURRENCY:-$default_concurrency}"
if ! [[ "$concurrency" =~ ^[1-9][0-9]*$ ]]; then
  printf 'OPENDASH_TEST_CONCURRENCY must be a positive integer.\n' >&2
  exit 2
fi

log_dir="$(mktemp -d "${TMPDIR:-/tmp}/opendash-tests.XXXXXX")" || exit 1
build_root="$(mktemp -d 'build/local-test-parallel.XXXXXX')" || {
  rm -rf "$log_dir"
  exit 1
}
pids=()
cleanup() {
  rm -rf "$log_dir"
  rm -rf "$build_root"
}
trap cleanup EXIT

printf 'Running %s test shards with concurrency %s per shard.\n' "$shards" "$concurrency"
themes_dir="${OPENDASH_THEMES_DIR:-$repo_root/../opendash-themes}"
if [[ ! -d "$themes_dir/tool" ]]; then
  printf 'Theme source checkout is missing at %s. Set OPENDASH_THEMES_DIR.\n' "$themes_dir" >&2
  exit 1
fi
(
  cd "$themes_dir/tool" || exit 1
  dart pub get || exit $?
  dart run bin/gallery.dart assemble
) || exit $?
"$script_dir/prepare-theme-migrations.sh" "$themes_dir" || exit $?

flutter pub get || exit $?

for ((shard = 0; shard < shards; shard++)); do
  shard_config="$log_dir/config-$shard"
  mkdir -p "$shard_config"
  XDG_CONFIG_HOME="$shard_config" flutter config \
    --build-dir="$build_root/shard-$shard" >/dev/null || exit $?
done

for ((shard = 0; shard < shards; shard++)); do
  XDG_CONFIG_HOME="$log_dir/config-$shard" flutter test --no-pub \
    --total-shards "$shards" \
    --shard-index "$shard" \
    --concurrency "$concurrency" \
    --reporter failures-only \
    "$@" >"$log_dir/shard-$shard.log" 2>&1 &
  pids+=("$!")
done

failed=0
for ((shard = 0; shard < shards; shard++)); do
  if wait "${pids[$shard]}"; then
    printf 'Shard %s/%s passed.\n' "$((shard + 1))" "$shards"
  else
    result=$?
    printf 'Shard %s/%s failed (exit %s):\n' "$((shard + 1))" "$shards" "$result" >&2
    cat "$log_dir/shard-$shard.log" >&2
    failed=1
  fi
done

if (( failed != 0 )); then
  exit 1
fi

printf 'All %s test shards passed.\n' "$shards"
