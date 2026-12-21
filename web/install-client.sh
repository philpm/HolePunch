#!/bin/sh
# Install a published native client without requiring a Rust toolchain.
set -eu

fail() { printf '%s\n' "Error: $*" >&2; exit 1; }
usage() {
  cat <<'EOF'
Usage: install-client.sh [--version VERSION] [--server URL]
                         [--archive FILE] [--checksum FILE] [--install-root DIR]

The server-hosted script defaults to the server's client version. A local
script requires --version. Use --archive with its adjacent .sha256 for offline
installation. --server starts interactive enrollment in the foreground.
EOF
}

default_version='__HOLEPUNCH_CLIENT_VERSION__'
case "$default_version" in __*) default_version= ;; esac
version=$default_version
server=
archive=
checksum=
install_root=${HOME:?HOME is required}/.local/share/holepunch-client
while [ "$#" -gt 0 ]; do
  case "$1" in
    --version|--server|--archive|--checksum|--install-root)
      [ "$#" -ge 2 ] || fail "Missing value for $1"
      case "$1" in
        --version) version=$2 ;;
        --server) server=$2 ;;
        --archive) archive=$2 ;;
        --checksum) checksum=$2 ;;
        --install-root) install_root=$2 ;;
      esac
      shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown option: $1" ;;
  esac
done
printf '%s\n' "$version" | LC_ALL=C grep -Eq '^v?[0-9]+\.[0-9]+\.[0-9]+([-.][A-Za-z0-9.-]+)?$' || fail 'Specify a valid release version with --version.'
version=${version#v}
[ -z "$checksum" ] || [ -n "$archive" ] || fail '--checksum requires --archive.'
[ -n "$install_root" ] || fail 'The installation directory cannot be empty.'

case "$(uname -s):$(uname -m)" in
  Linux:x86_64|Linux:amd64) target=x86_64-unknown-linux-gnu ;;
  Linux:aarch64|Linux:arm64) target=aarch64-unknown-linux-gnu ;;
  Darwin:x86_64) target=x86_64-apple-darwin ;;
  Darwin:arm64|Darwin:aarch64) target=aarch64-apple-darwin ;;
  *) fail 'Unsupported platform. Use a compatible release package or build for this device.' ;;
esac
for command in tar awk grep mktemp; do
  command -v "$command" >/dev/null 2>&1 || fail "$command is required."
done
if command -v sha256sum >/dev/null 2>&1; then
  hash_command=sha256sum
elif command -v shasum >/dev/null 2>&1; then
  hash_command=shasum
else
  fail 'sha256sum or shasum is required.'
fi
if [ -n "$server" ]; then
  # Isolate fatal redirection errors from POSIX special builtins (e.g. dash).
  ( : </dev/tty ) 2>/dev/null || fail 'Interactive enrollment requires a terminal.'
fi

umask 077
name=holepunch-selfhost-$version-$target
work=$(mktemp -d "${TMPDIR:-/tmp}/holepunch-client.XXXXXXXX")
stage=
lock=
cleanup() {
  [ -z "$stage" ] || rm -rf "$stage"
  [ -z "$lock" ] || rmdir "$lock" 2>/dev/null || :
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$install_root"
install_root=$(CDPATH= cd -- "$install_root" && pwd -P)
destination=$install_root/$version-$target
lock_path=$install_root/.install-$version-$target.lock
mkdir "$lock_path" 2>/dev/null || fail "Another installation may be in progress: $lock_path"
lock=$lock_path
if [ -e "$destination" ]; then
  [ -x "$destination/bin/holepunch-client" ] && [ -x "$destination/bin/rathole" ] || fail "Incomplete installation exists at $destination; remove or move it first."
  printf 'Using existing client at %s\n' "$destination"
else
  if [ -z "$archive" ]; then
    command -v curl >/dev/null 2>&1 || fail 'curl is required for downloads.'
    archive=$work/$name.tar.gz
    checksum=$archive.sha256
    base=https://github.com/philpm/HolePunch/releases/download/v$version
    printf 'Downloading client release %s for %s...\n' "$version" "$target"
    curl --proto '=https' --tlsv1.2 -fsSL "$base/$name.tar.gz" -o "$archive" || fail 'Release download failed. Check that the requested version and platform are published.'
    curl --proto '=https' --tlsv1.2 -fsSL "$base/$name.tar.gz.sha256" -o "$checksum" || fail 'Release checksum download failed.'
  else
    [ -f "$archive" ] || fail 'The archive does not exist.'
    checksum=${checksum:-$archive.sha256}
  fi
  [ -f "$checksum" ] || fail 'The archive checksum file does not exist.'
  expected=$(awk -v name="$(basename "$archive")" 'NF == 2 && ($2 == name || $2 == "*" name) {print tolower($1)}' "$checksum")
  case "$expected" in *[!0-9a-f]*|'') fail 'Invalid or missing SHA256 checksum.' ;; esac
  [ "${#expected}" -eq 64 ] || fail 'Invalid or duplicate SHA256 checksum.'
  if [ "$hash_command" = sha256sum ]; then
    actual=$(sha256sum "$archive" | awk '{print $1}')
  else
    actual=$(shasum -a 256 "$archive" | awk '{print $1}')
  fi
  [ "$actual" = "$expected" ] || fail 'Archive SHA256 verification failed.'
  tar -tzf "$archive" > "$work/members" || fail 'Cannot read the release archive.'
  stage=$(mktemp -d "$install_root/.install.XXXXXXXX")
  mkdir "$stage/bin"
  for binary in holepunch-client rathole; do
    member=$name/bin/$binary
    count=$(awk -v name="$member" '$0 == name {count++} END {print count+0}' "$work/members")
    [ "$count" -eq 1 ] || fail "Expected exactly one $member in the release archive."
    tar -xOzf "$archive" "$member" > "$stage/bin/$binary" || fail "Cannot extract $binary."
    [ -s "$stage/bin/$binary" ] || fail "Empty $binary in the release archive."
    chmod 700 "$stage/bin/$binary"
  done
  mv "$stage" "$destination"
  stage=
  printf 'Installed client and rathole in %s/bin\n' "$destination"
fi

rmdir "$lock"
lock=
client=$destination/bin/holepunch-client
printf 'Client command: "%s"\n' "$client"
if [ -n "$server" ]; then
  printf '%s\n' 'Enter the one-time enrollment code from the web console when prompted.'
  "$client" connect --server "$server" </dev/tty
else
  printf '%s\n' 'Run the client with connect --server URL to enroll.'
fi
