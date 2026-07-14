#!/usr/bin/env bash
# Map the action's inputs to an `driverforge <command>` invocation and exec it.
# Runs only when `command` is set (the action.yml step is gated on it).
#
# LOCKSTEP: the flag mapping here is kept identical to
# anvil-buildkite-plugin/lib/anvil-run.bash. Change both together.
set -euo pipefail

is_true() { case "${1:-}" in true | yes | 1) return 0 ;; *) return 1 ;; esac }

args=("$INPUT_COMMAND")

[ -n "${INPUT_PROJECT_DIR:-}" ] && args+=(--project-dir "$INPUT_PROJECT_DIR")
[ -n "${INPUT_CONFIGURATION:-}" ] && args+=(--configuration "$INPUT_CONFIGURATION")

# increment: "true" -> bare flag (CLI default bump); a value -> --increment=<value>
case "${INPUT_INCREMENT:-}" in
  "" | false | no) : ;;
  true | yes) args+=(--increment) ;;
  *) args+=("--increment=${INPUT_INCREMENT}") ;;
esac

# encrypt: omit = leave driver.xml as authored; true = force on; false = force off.
# The CLI's --encrypt is a boolean (--encrypt / --encrypt=false), not a mode value.
case "${INPUT_ENCRYPT:-}" in
  "") : ;;
  true | yes | 1) args+=(--encrypt) ;;
  false | no | 0) args+=(--encrypt=false) ;;
  *)
    printf '::error::%s\n' "encrypt must be true or false (got '${INPUT_ENCRYPT}')" >&2
    exit 1
    ;;
esac

if is_true "${INPUT_SOURCEMAP:-}"; then args+=(--sourcemap); fi
if is_true "${INPUT_UNPACK:-}"; then args+=(--unpack); fi
if is_true "${INPUT_DEPLOY:-}"; then args+=(--deploy); fi
if is_true "${INPUT_SYNC:-}"; then args+=(--sync); fi

if is_true "${INPUT_DEPLOY:-}" && is_true "${INPUT_SYNC:-}"; then
  printf '::error::%s\n' "deploy and sync are mutually exclusive" >&2
  exit 1
fi

# args escape hatch: appended verbatim (intentional word-split).
if [ -n "${INPUT_ARGS:-}" ]; then
  # shellcheck disable=SC2206
  extra=(${INPUT_ARGS})
  args+=("${extra[@]}")
fi

printf '+ driverforge %s\n' "${args[*]}" >&2
exec driverforge "${args[@]}"
