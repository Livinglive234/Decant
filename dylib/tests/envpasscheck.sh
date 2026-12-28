#!/bin/sh
# A launch option named DECANT_ENV_FOO reaches the game as FOO, except where that
# would replace something the launch sets for itself.
set -e
SRC="${1:-$(dirname "$0")/../feats/compat_run.sh}"
[ -f "$SRC" ] || { echo "envpasscheck: $SRC not present, skipped"; exit 0; }

# The reserved names are shared with the plugin loop, so that comes along with it.
block=$(sed -n '/^np_conf_has() {/,/^}$/p; /^np_conf_value() {/,/^}$/p; /^np_conf_values() {/,/^}$/p; /^np_feat_first() {/,/^}$/p; /^np_feat_cw_of() {/,/^}$/p; /^np_feat_for_tool() {/,/^}$/p; /^np_env_reserved() {/,/^}$/p; /^np_env_passed=/,/^done$/p' "$SRC")
case "$block" in
  *np_env_reserved*DECANT_ENV_*) ;;
  *) echo "FAIL: the passthrough loop was not found in $SRC"; exit 1 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
printf '%s\n' "$block" > "$work/block.sh"

forwarded() {
  # shellcheck disable=SC2016 # the block expands inside the child shell, not here
  env -i PATH="$PATH" log=/dev/null "$@" \
    sh -c 'w=$1; . "$w/block.sh"; for n in $np_env_names; do eval "v=\$DECANT_ENV_$n"
      printf "%s\n" "$n=$v"; done' sh "$work" |
    sed -e '/^--env$/d' -e '/^$/d' | LC_ALL=C sort | tr '\n' ' '
}

fail=0
ok() { if [ "$2" = "$3" ]; then echo "  ok    $1"; else
  echo "  FAIL  $1 (want [$3], got [$2])"; fail=1; fi; }

ok "nothing set forwards nothing" "$(forwarded)" ""
ok "one option reaches the game under its own name" \
  "$(forwarded DECANT_ENV_FRAMESCOPE_HZ=60)" "FRAMESCOPE_HZ=60 "
ok "several are each forwarded" \
  "$(forwarded DECANT_ENV_A_ONE=1 DECANT_ENV_B_TWO=2)" "A_ONE=1 B_TWO=2 "
ok "a value with spaces survives" \
  "$(forwarded DECANT_ENV_MSG='two words')" "MSG=two words "
ok "an empty value is still passed" "$(forwarded DECANT_ENV_EMPTY=)" "EMPTY= "

# The launch sets these itself; letting a game replace them breaks it in ways that look
# like Decant is at fault.
for reserved in CX_ROOT WINEPREFIX PATH HOME STEAM_DYLD_INSERT_LIBRARIES STEAM_COMPAT_APP_ID \
  WINEDLLOVERRIDES WINEMSYNC DYLD_INSERT_LIBRARIES DYLD_LIBRARY_PATH DECANT_FEATURE_DYLIBS \
  DECANT_GAME_CWD CX_APPLEGPTK_LIBD3DSHARED_PATH UID EUID PPID SHELLOPTS BASHOPTS; do
  ok "$reserved is refused" "$(forwarded "DECANT_ENV_$reserved=x")" ""
done
ok "Wine's own settings still pass" \
  "$(forwarded DECANT_ENV_WINEDEBUG=+loaddll DECANT_ENV_WINEESYNC=1)" "WINEDEBUG=+loaddll WINEESYNC=1 "
ok "a name the script uses itself reaches the game as given" \
  "$(forwarded DECANT_ENV_name=HELLO DECANT_ENV_log=x)" "log=x name=HELLO "
ok "a refusal does not stop the rest" \
  "$(forwarded DECANT_ENV_CX_ROOT=x DECANT_ENV_KEEP=yes)" "KEEP=yes "

scoped="$(printf 'DECANT_ENV_SCOPED\tlabel\tS\nDECANT_ENV_SCOPED\tcompatible_with\tdecant-proton-fex*')"
ok "a row for another tool stays out" \
  "$(forwarded np_conf_feat_table="$scoped" np_tool_name=decant-proton-26.3 np_flavor=rosetta DECANT_ENV_SCOPED=1 DECANT_ENV_KEEP=yes)" "KEEP=yes "
ok "a row for this tool goes through" \
  "$(forwarded np_conf_feat_table="$scoped" np_tool_name=decant-proton-fex np_flavor=fex DECANT_ENV_SCOPED=1)" "SCOPED=1 "

flav="$(printf 'DECANT_ENV_FEXONLY\tlabel\tF\nDECANT_ENV_FEXONLY\tcompatible_with\tfex\nDECANT_ENV_QUIET\tlabel\tQ')"
ok "a flavor matches the layer, not one install of it" \
  "$(forwarded np_conf_feat_table="$flav" np_tool_name=decant-proton-fex-rosetta np_flavor=fex DECANT_ENV_FEXONLY=1 DECANT_ENV_QUIET=1)" "FEXONLY=1 QUIET=1 "
ok "and only the row that said nothing goes through on rosetta" \
  "$(forwarded np_conf_feat_table="$flav" np_tool_name=decant-proton-26.3 np_flavor=rosetta DECANT_ENV_FEXONLY=1 DECANT_ENV_QUIET=1)" "QUIET=1 "

chain="$(printf 'DECANT_ROOT\tlabel\tR\nDECANT_ROOT\tcompatible_with\tfex\nDECANT_ENV_KID\tlabel\tK\nDECANT_ENV_KID\tdepends\tDECANT_ROOT')"
ok "a value row inherits its parent's answer" \
  "$(forwarded np_conf_feat_table="$chain" np_tool_name=decant-proton-fex np_flavor=fex DECANT_ENV_KID=1)" "KID=1 "
ok "and loses it where the parent has none" \
  "$(forwarded np_conf_feat_table="$chain" np_tool_name=decant-proton-26.3 np_flavor=rosetta DECANT_ENV_KID=1)" ""

# The name comes out of a sed capture, so anything that is not a C identifier never
# reaches the eval below it.
ok "a name with a dash is not matched" "$(forwarded 'DECANT_ENV_BAD-NAME=x')" ""
ok "the bare prefix is not matched" "$(forwarded 'DECANT_ENV_=x')" ""

[ "$fail" -eq 0 ] || exit 1
echo "==> envpasscheck: launch options reach the game, reserved names do not"
