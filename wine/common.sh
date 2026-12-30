# shellcheck shell=sh
# shellcheck disable=SC2154  # $dl is set by build.sh or package.sh, which source this file
# Shared by build.sh and package.sh. Expects $dl to be set.

# name, url, sha256
fetch() {
    [ -f "$dl/$1" ] || curl -sSfL -o "$dl/$1" "$2"
    echo "$3  $dl/$1" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $1" >&2; exit 1; }
}
