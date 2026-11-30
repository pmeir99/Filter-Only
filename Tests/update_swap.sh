#!/bin/bash
set -euo pipefail
helper=$1
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
exercise() {
  local mode="$1" token target work old candidate
  token=$(uuidgen | tr '[:lower:]' '[:upper:]')
  target="$stage/Filter Only.app"
  work="$stage/.FilterOnly-update-$token"
  candidate="$work/Filter Only.app"
  old="$target/Contents/MacOS"
  mkdir -p "$old" "$candidate/Contents/MacOS"
  cat > "$old/FilterOnly" <<'SCRIPT'
#!/bin/bash
exit 0
SCRIPT
  echo original > "$target/version"
  echo replacement > "$candidate/version"
  if [[ "$mode" == success ]]; then
    cat > "$candidate/Contents/MacOS/FilterOnly" <<'SCRIPT'
#!/bin/bash
touch "${TMPDIR%/}/FilterOnly-ready-$2"
SCRIPT
  else
    printf '#!/bin/bash\nexit 23\n' > "$candidate/Contents/MacOS/FilterOnly"
  fi
  chmod +x "$old/FilterOnly" "$candidate/Contents/MacOS/FilterOnly"
  # A real child PID which has exited before the installer starts.
  (exit 0) & child=$!
  wait "$child"
  if [[ "$mode" == success ]]; then
    "$helper" "$child" "$target" "$candidate" "$token"
    [[ "$(cat "$target/version")" == replacement ]]
  else
    if "$helper" "$child" "$target" "$candidate" "$token"; then exit 1; fi
    [[ "$(cat "$target/version")" == original ]]
  fi
  [[ ! -e "$work" ]]
  rm -rf "$target"
}
exercise success
exercise rollback
