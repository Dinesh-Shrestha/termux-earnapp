#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../earnapp-setup.sh"

pass=0
fail=0

t_eq() {
  local name=$1 expected=$2 actual=$3
  if [ "$expected" = "$actual" ]; then
    pass=$((pass + 1))
    printf 'PASS  %s\n' "$name"
  else
    fail=$((fail + 1))
    printf 'FAIL  %s (expected=%q actual=%q)\n' "$name" "$expected" "$actual" >&2
  fi
}

t_contains() {
  local name=$1 needle=$2
  shift 2
  if list_contains "$needle" "$@"; then
    pass=$((pass + 1))
    printf 'PASS  %s\n' "$name"
  else
    fail=$((fail + 1))
    printf 'FAIL  %s (missing %s)\n' "$name" "$needle" >&2
  fi
}

t_not_contains() {
  local name=$1 needle=$2
  shift 2
  if list_contains "$needle" "$@"; then
    fail=$((fail + 1))
    printf 'FAIL  %s (unexpected %s)\n' "$name" "$needle" >&2
  else
    pass=$((pass + 1))
    printf 'PASS  %s\n' "$name"
  fi
}

t_has() {
  local name=$1 needle=$2 hay=$3
  case "$hay" in
    *"$needle"*) pass=$((pass + 1)); printf 'PASS  %s\n' "$name" ;;
    *) fail=$((fail + 1)); printf 'FAIL  %s (missing %s)\n' "$name" "$needle" >&2 ;;
  esac
}

t_not_has() {
  local name=$1 needle=$2 hay=$3
  case "$hay" in
    *"$needle"*)
      fail=$((fail + 1)); printf 'FAIL  %s (unexpected %s)\n' "$name" "$needle" >&2 ;;
    *) pass=$((pass + 1)); printf 'PASS  %s\n' "$name" ;;
  esac
}

plan_of() {
  printf '%s\n' "$1" | sed -n 's/^.*\[INFO\] Setup plan: //p' | head -n 1
}

reset_state
parse_args
t_eq "no args -> menu mode" "menu" "$MODE"

reset_state
parse_args --earnapp
t_eq "--earnapp sets flags mode" "flags" "$MODE"
t_contains "--earnapp requests earnapp" earnapp "${REQUESTED[@]}"

reset_state
parse_args --speedtest-go
t_contains "--speedtest-go requests package" speedtest-go "${REQUESTED[@]}"
resolve_request speedtest-go >/dev/null
t_eq "speedtest-go resolves base dependency" "base speedtest-go" "${_ord[*]}"

reset_state
parse_args --all
t_contains "--all includes speedtest-go" speedtest-go "${REQUESTED[@]}"

reset_state
parse_args --all --no-speedtest-go
t_not_contains "--no-speedtest-go strips optional package" speedtest-go "${REQUESTED[@]}"

reset_state
parse_args --recovery
t_contains "--recovery requests recovery" recovery "${REQUESTED[@]}"
resolve_request recovery >/dev/null
t_eq "recovery resolves base and boot" "base boot recovery" "${_ord[*]}"

reset_state
parse_args --all
t_contains "--all includes recovery" recovery "${REQUESTED[@]}"

reset_state
parse_args --all --no-recovery
t_not_contains "--no-recovery strips recovery" recovery "${REQUESTED[@]}"

reset_state
t_contains "recovery conflicts with --no-boot" "[ERROR] --no-boot conflicts with the resolved plan: a requested component depends on boot" "$( ( parse_args --recovery --no-boot; run_setup ) 2>&1 )"

reset_state
parse_args --all --no-sshd
t_contains    "--all keeps boot"              boot        "${REQUESTED[@]}"
t_contains    "--all keeps earnapp"           earnapp     "${REQUESTED[@]}"
t_not_contains "--no-sshd strips sshd"         sshd        "${REQUESTED[@]}"
t_contains    "--no-sshd keeps other comps"   cloudflared "${REQUESTED[@]}"

reset_state
parse_args --no-sshd
t_eq "--no-sshd alone starts from all, flags mode" "flags" "$MODE"
t_contains    "--no-sshd alone keeps udocker" udocker "${REQUESTED[@]}"
t_not_contains "--no-sshd alone strips sshd"   sshd    "${REQUESTED[@]}"

reset_state
parse_args --uuid "sdk-node-$(printf 'a%.0s' $(seq 1 32))"
t_eq "--uuid captured" "sdk-node-$(printf 'a%.0s' $(seq 1 32))" "$CLI_UUID"

reset_state
if ( parse_args --unknown-flag ) >/dev/null 2>&1; then
  fail=$((fail + 1)); printf 'FAIL  unknown flag must die\n' >&2
else
  pass=$((pass + 1)); printf 'PASS  unknown flag dies\n'
fi

if bash "$SCRIPT_DIR/../earnapp-setup.sh" --help >/dev/null 2>&1; then
  pass=$((pass + 1)); printf 'PASS  --help exits 0\n'
else
  fail=$((fail + 1)); printf 'FAIL  --help exits nonzero\n' >&2
fi

reset_state
if ( parse_args --uuid --dry-run ) >/dev/null 2>&1; then
  fail=$((fail + 1)); printf 'FAIL  --uuid with flag value must die\n' >&2
else
  pass=$((pass + 1)); printf 'PASS  --uuid rejects a flag as value\n'
fi

reset_state
t_contains "dep skip rejected" "[ERROR] --no-udocker conflicts with the resolved plan: a requested component depends on udocker" "$( ( parse_args --all --no-udocker; run_setup ) 2>&1 )"

if ( run_component bogus ) >/dev/null 2>&1; then
  fail=$((fail + 1)); printf 'FAIL  unknown component must die\n' >&2
else
  pass=$((pass + 1)); printf 'PASS  unknown component dies\n'
fi

reset_state
is_termux() { return 0; }
if menu </dev/null >/dev/null 2>&1; then
  pass=$((pass + 1)); printf 'PASS  menu EOF exits cleanly\n'
else
  fail=$((fail + 1)); printf 'FAIL  menu EOF must exit 0\n' >&2
fi
unset -f is_termux

reset_state
DRY_RUN=1
MOCKDIR30="$(mktemp -d)"
_wd_home="$(mktemp -d)"
out=$(HOME="$_wd_home" PREFIX="$_wd_home/prefix" SVDIR="" PATH="$MOCKDIR30" menu_run sshd 2>&1); rc=$?
rm -rf "$MOCKDIR30" "$_wd_home"
t_eq "menu_run sshd resolves to base boot sshd" "base boot sshd" "$(plan_of "$out")"
t_has "menu_run sshd refreshes package lists" "pkg update -y" "$out"
t_has "menu_run sshd reaches the sshd component" "=== sshd ===" "$out"
t_has "service plan explains current-shell service commands" '. "$PREFIX/etc/profile.d/start-services.sh"' "$out"
t_has "service plan offers reopening Termux" "open a new Termux session" "$out"

reset_state
DRY_RUN=1
_wd_h="$(mktemp -d)"
_wd_m="$(mktemp -d)"
_wd_o=$(HOME="$_wd_h" PREFIX="$_wd_h/prefix" SVDIR="$_wd_h/prefix/var/service" PATH="$_wd_m" menu_run sshd 2>&1)
rm -rf "$_wd_m" "$_wd_h"
case "$_wd_o" in
  *'. "$PREFIX/etc/profile.d/start-services.sh"'*)
    fail=$((fail + 1)); printf 'FAIL  service plan suppresses notice when Termux services are already loaded\n' >&2 ;;
  *) pass=$((pass + 1)); printf 'PASS  service plan suppresses notice when Termux services are already loaded\n' ;;
esac

_wd_pu="$(printf '%s\n' "$out" | grep -n 'pkg update -y' | head -n 1 | cut -d: -f1)"
_wd_sshd="$(printf '%s\n' "$out" | grep -n '=== sshd ===' | head -n 1 | cut -d: -f1)"
t_eq "menu_run runs base before sshd" "ordered" \
  "$([ -n "$_wd_pu" ] && [ -n "$_wd_sshd" ] && [ "$_wd_pu" -lt "$_wd_sshd" ] && echo ordered || echo misordered)"

for _wd_opt in boot udocker; do
  reset_state
  DRY_RUN=1
  _wd_m="$(mktemp -d)"
  _wd_h="$(mktemp -d)"
  _wd_o=$(HOME="$_wd_h" PATH="$_wd_m" menu_run "$_wd_opt" 2>&1)
  rm -rf "$_wd_m" "$_wd_h"
  t_eq "menu_run $_wd_opt resolves dependencies" "base $_wd_opt" "$(plan_of "$_wd_o")"
done

reset_state
DRY_RUN=1
_wd_m="$(mktemp -d)"
_wd_h="$(mktemp -d)"
_wd_o=$(HOME="$_wd_h" PATH="$_wd_m" menu_run cloudflared 2>&1)
rm -rf "$_wd_m" "$_wd_h"
t_eq "menu_run cloudflared includes service prerequisites" "base boot cloudflared" "$(plan_of "$_wd_o")"

reset_state
DRY_RUN=1
MOCKDIR42="$(mktemp -d)"
_wd_h="$(mktemp -d)"
_wd_o=$(HOME="$_wd_h" PATH="$MOCKDIR42" menu_run speedtest-go 2>&1)
rm -rf "$MOCKDIR42" "$_wd_h"
t_eq "menu_run speedtest-go resolves base dependency" "base speedtest-go" "$(plan_of "$_wd_o")"
t_has "menu_run speedtest-go refreshes Termux package lists" "pkg update -y" "$_wd_o"
t_has "menu_run speedtest-go installs Termux package" "pkg install speedtest-go -y" "$_wd_o"
case "$_wd_o" in
  *'. "$PREFIX/etc/profile.d/start-services.sh"'*)
    fail=$((fail + 1)); printf 'FAIL  speedtest-go does not show service shell notice\n' >&2 ;;
  *) pass=$((pass + 1)); printf 'PASS  speedtest-go does not show service shell notice\n' ;;
esac

reset_state
DRY_RUN=1
MOCKDIR43="$(mktemp -d)"
_wd_h="$(mktemp -d)"
_wd_o=$( { is_termux() { return 0; }
  HOME="$_wd_h" PATH="$MOCKDIR43:/usr/bin:/bin" menu
} <<< "7" 2>&1 )
rm -rf "$MOCKDIR43" "$_wd_h"
t_has "menu exposes speedtest-go option" "7. speedtest-go cli" "$_wd_o"
t_eq "menu option 7 dispatches speedtest-go" "base speedtest-go" "$(plan_of "$_wd_o")"

reset_state
DRY_RUN=1
MOCKDIR44="$(mktemp -d)"
_wd_h="$(mktemp -d)"
_wd_o=$( { is_termux() { return 0; }
  HOME="$_wd_h" PATH="$MOCKDIR44:/usr/bin:/bin" menu
} <<< "8" 2>&1 )
rm -rf "$MOCKDIR44" "$_wd_h"
t_has "menu exposes recovery option" "8. Scheduled recovery job" "$_wd_o"
t_eq "menu option 8 dispatches recovery" "base boot recovery" "$(plan_of "$_wd_o")"

reset_state
DRY_RUN=1
REQUESTED=(stale-garbage)
MOCKDIR31="$(mktemp -d)"
_wd_h="$(mktemp -d)"
_wd_req=$( { HOME="$_wd_h" PATH="$MOCKDIR31" menu_run base >/dev/null 2>&1; printf '%s\n' "${REQUESTED[*]}"; } )
rm -rf "$MOCKDIR31" "$_wd_h"
t_eq "menu_run rebuilds REQUESTED from its arguments" "base" "$_wd_req"

reset_state
DRY_RUN=0
MOCKDIR32="$(mktemp -d)"
_wd_o=$( { PATH="$MOCKDIR32" menu_run sshd; printf 'SENTINEL\n'; } 2>&1)
rm -rf "$MOCKDIR32"
t_has "menu_run survives a failing component" "SENTINEL" "$_wd_o"
t_has "menu_run logs the failure" "Setup did not complete; returning to menu" "$_wd_o"

reset_state
DRY_RUN=1
MOCKDIR33="$(mktemp -d)"
_wd_h="$(mktemp -d)"
_wd_o=$( { is_termux() { return 0; }
  HOME="$_wd_h" PATH="$MOCKDIR33:/usr/bin:/bin" menu
  printf 'SENTINEL\n'; } <<< "3
0" 2>&1 )
rm -rf "$MOCKDIR33" "$_wd_h"
t_eq "menu option 3 resolves dependencies" "base boot sshd" "$(plan_of "$_wd_o")"

reset_state
DRY_RUN=1
MOCKDIR34="$(mktemp -d)"
_wd_h="$(mktemp -d)"
out=$(HOME="$_wd_h" PATH="$MOCKDIR34" menu_run base boot sshd cloudflared udocker earnapp 2>&1)
rm -rf "$MOCKDIR34" "$_wd_h"
t_eq "menu_run keeps every argument" "base boot sshd cloudflared udocker earnapp" "$(plan_of "$out")"

reset_state
DRY_RUN=1
MOCKDIR35="$(mktemp -d)"
_wd_h="$(mktemp -d)"
HOME="$_wd_h" PATH="$MOCKDIR35" menu_run base boot sshd >/dev/null 2>&1; _wd_rc=$?
rm -rf "$MOCKDIR35" "$_wd_h"
t_eq "menu_run returns 0 on success" "0" "$_wd_rc"

reset_state
DRY_RUN=0
MOCKDIR36="$(mktemp -d)"
PATH="$MOCKDIR36" menu_run sshd >/dev/null 2>&1; _wd_rc=$?
rm -rf "$MOCKDIR36"
t_eq "menu_run returns non-zero on failure" "1" "$_wd_rc"

reset_state
DRY_RUN=1
MOCKDIR37="$(mktemp -d)"
_wd_h="$(mktemp -d)"
_wd_o=$( { is_termux() { return 0; }
  HOME="$_wd_h" PATH="$MOCKDIR37:/usr/bin:/bin" menu
  printf 'SENTINEL\n'; } <<< "3
0
3
0" 2>&1 )
rm -rf "$MOCKDIR37" "$_wd_h"
t_eq "menu exits after a successful option" "1" "$(printf '%s\n' "$_wd_o" | grep -c 'Select an option')"

reset_state
DRY_RUN=1
MOCKDIR38="$(mktemp -d)"
_wd_h="$(mktemp -d)"
_wd_o=$(HOME="$_wd_h" PREFIX="$_wd_h/prefix" PATH="$MOCKDIR38:/usr/bin:/bin" menu_run base 2>&1)
_apt_i=$(printf '%s\n' "$_wd_o" | grep -n '\[run\] apt-config dump' | head -n 1 | cut -d: -f1)
_upd_i=$(printf '%s\n' "$_wd_o" | grep -n 'pkg update -y' | head -n 1 | cut -d: -f1)
t_eq "base dispatch installs repair hooks before package work" "yes" \
  "$([ -n "$_apt_i" ] && [ -n "$_upd_i" ] && [ "$_apt_i" -lt "$_upd_i" ] && echo yes)"
rm -rf "$MOCKDIR38" "$_wd_h"

# --- Menu UI ---------------------------------------------------------------
_wd_hdr_file="$(mktemp)"
print_menu_header >"$_wd_hdr_file" 2>/dev/null
_wd_hdr=$(cat "$_wd_hdr_file")
t_has "menu header shows the title" "Termux EarnApp Setup" "$_wd_hdr"
for _wd_field in Hostname Platform Architecture "CPU Cores" "Total RAM" \
  "Available RAM" "Total Storage" "Free Storage" "Local IP"; do
  t_has "menu header shows $_wd_field" "$_wd_field:" "$_wd_hdr"
done
t_not_has "menu header omits the user line" "User:" "$_wd_hdr"
t_has "menu header labels 1024-based sizes as GiB" "GiB" "$_wd_hdr"
t_not_has "menu header does not mislabel GiB as GB" "GB" "$_wd_hdr"
t_has "menu header divides the banner with a rule" \
  "------------------------------------------" "$_wd_hdr"
t_has "menu header leaves a gap below architecture" $'\n\nCPU Cores:' \
  "$_wd_hdr"
t_eq "menu header leaves gaps below architecture and above the options" "2" \
  "$(grep -c '^$' "$_wd_hdr_file")"
rm -f "$_wd_hdr_file"

_wd_clear=$(menu_clear_sequence | od -An -tx1 | tr -d ' \n')
t_eq "menu clear keeps scrollback history" "1b5b481b5b324a" "$_wd_clear"

_wd_clear_on=$( (DRY_RUN=0; EARNAPP_UI_STDOUT_TTY=1; clear_screen) \
  | od -An -tx1 | tr -d ' \n')
t_eq "clear_screen redraws when attached to a terminal" "1b5b481b5b324a" \
  "$_wd_clear_on"
_wd_clear_off=$( (DRY_RUN=1; EARNAPP_UI_STDOUT_TTY=1; clear_screen) \
  | od -An -tx1 | tr -d ' \n')
t_eq "clear_screen stays quiet in dry-run" "" "$_wd_clear_off"
_wd_clear_off=$( (DRY_RUN=0; EARNAPP_UI_STDOUT_TTY=0; clear_screen) \
  | od -An -tx1 | tr -d ' \n')
t_eq "clear_screen stays quiet when output is redirected" "" "$_wd_clear_off"

_wd_menu_out=$( { DRY_RUN=1; is_termux() { return 0; }
  menu <<< "0"
} 2>&1 )
for _wd_label in \
  '1. Update / upgrade + APT hooks' \
  '2. Termux services + boot' \
  '3. OpenSSH server' \
  '4. Cloudflared' \
  '5. udocker' \
  '6. EarnApp install / repair (1, 2, 5)' \
  '7. speedtest-go cli' \
  '8. Scheduled recovery job' \
  '9. Install / repair all (1-8)' \
  '0. Quit'; do
  _wd_label_found=0
  while IFS= read -r _wd_line; do
    [ "$_wd_line" = "$_wd_label" ] && _wd_label_found=1
  done <<< "$_wd_menu_out"
  t_eq "menu option line: $_wd_label" "1" "$_wd_label_found"
done
t_has "menu leaves a gap above the options" \
  $'------------------------------------------\n\n1. Update' "$_wd_menu_out"
t_has "menu leaves a gap before the prompt" \
  $'\n\nSelect an option (0-9)' "$_wd_menu_out"

reset_state
_wd_h="$(mktemp -d)"
_wd_m="$(mktemp -d)"
_wd_o=$( { DRY_RUN=0; EARNAPP_UI_STDOUT_TTY=1; is_termux() { return 0; }
  HOME="$_wd_h" PATH="$_wd_m:/usr/bin:/bin" menu
} <<< "0" 2>&1 )
rm -rf "$_wd_h" "$_wd_m"
t_has "menu clears the screen before each redraw" \
  $'\033[H\033[2JTermux EarnApp Setup' "$_wd_o"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
