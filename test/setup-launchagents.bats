#!/usr/bin/env bats

load "helpers/common"

# Every user LaunchAgent in macos/, so adding one does not need this file edited.
#
# The __DOTFILES__ placeholder is what separates them from the system daemon
# alongside: an agent runs a script out of this repo, so install.zsh has to
# substitute the repo path into it. The daemon calls sysctl by absolute path and
# is loaded into a different domain, so the rules below do not apply to it.
agent_plists() {
  grep -l '__DOTFILES__' "$REPO_DIR"/macos/*.plist
}

@test "user plists carry no hardcoded user path" {
  offenders=0
  while IFS= read -r plist; do
    hits=$(grep -c '/Users/' "$plist") || hits=0
    if [ "$hits" -ne 0 ]; then echo "HARDCODED: $plist"; offenders=$((offenders + 1)); fi
  done < <(agent_plists)
  [ "$offenders" -eq 0 ]
}

@test "install.zsh installs every user LaunchAgent" {
  missing=0
  while IFS= read -r plist; do
    label=$(basename "$plist" .plist)
    hits=$(grep -cF "$label" "$REPO_DIR/setup/install.zsh") || hits=0
    if [ "$hits" -eq 0 ]; then echo "NOT INSTALLED: $label"; missing=$((missing + 1)); fi
  done < <(agent_plists)
  [ "$missing" -eq 0 ]
}

@test "install.zsh の確認文は入れる LaunchAgent をすべて挙げる" {
  # The prompt is all the person sees before saying yes.
  prompt=$(grep -F 'util::confirm "Install user LaunchAgents' "$REPO_DIR/setup/install.zsh")
  missing=0
  while IFS= read -r plist; do
    name=$(basename "$plist" .plist)
    hits=$(printf '%s\n' "$prompt" | grep -cF -- "${name#local.}") || hits=0
    if [ "$hits" -eq 0 ]; then echo "NOT IN PROMPT: ${name#local.}"; missing=$((missing + 1)); fi
  done < <(agent_plists)
  [ "$missing" -eq 0 ]
}

@test "session-digest is asked for on its own, saying what it pushes" {
  prompt=$(grep -F 'util::confirm "Install user LaunchAgents' "$REPO_DIR/setup/install.zsh")
  [ "$(printf '%s\n' "$prompt" | grep -F 'session-digest' | grep -c 'disk-guard')" -eq 0 ]
  printf '%s\n' "$prompt" | grep -F 'session-digest' | grep -qF 'on GitHub'
}

# Run the live block with stubs and print the agents it would install.
chosen_agents() {
  block=$(sed -n '/^agents=()/,/^if (( /p' "$REPO_DIR/setup/install.zsh" | sed '$d')
  printf '%s\n' "$2" | env -u CI -u GITHUB_ACTIONS HOME="$TEST_TMPDIR" FORCE="$1" zsh -c \
    'source "$1/setup/util.zsh"; util::is_ci() { return 1; }; eval "$2"; print -l "agent: "$^agents' \
    _ "$REPO_DIR" "$block"
}

@test "FORCE=1 installs the local agents but never session-digest" {
  make_tmpdir
  out=$(chosen_agents 1 "")
  [ ! -e "$TEST_TMPDIR/.config/session-digest" ]
  rm -rf "$TEST_TMPDIR"
  printf '%s\n' "$out" | grep -qx 'agent: local.disk-guard'
  [ "$(printf '%s\n' "$out" | grep -c 'agent: local.session-digest')" -eq 0 ]
}

@test "session-digest is installed only on an explicit yes" {
  make_tmpdir
  chosen_agents 0 "$(printf 'n\ny')" | grep -qx 'agent: local.session-digest'
  [ "$(chosen_agents 0 "$(printf 'y\nn')" | grep -c 'agent: local.session-digest')" -eq 0 ]
  [ "$(cat "$TEST_TMPDIR/.config/session-digest/allowlist")" = 'cmb-sy/dotfiles' ]
  rm -rf "$TEST_TMPDIR"
}

@test "install.zsh substitutes and bootstraps on live code, not in a comment" {
  code=$(grep -v '^[[:space:]]*#' "$REPO_DIR/setup/install.zsh")
  printf '%s' "$code" | grep -qF 'sed -e "s|__DOTFILES__|'
  printf '%s' "$code" | grep -qF 'launchctl bootstrap "gui/$(id -u)"'
}

@test "plist placeholder substitution produces loadable plists" {
  while IFS= read -r plist; do
    label=$(basename "$plist" .plist)
    out="$BATS_TEST_TMPDIR/$label.plist"
    sed "s|__DOTFILES__|$REPO_DIR|g" "$plist" > "$out"
    plutil -lint "$out"
    # The program must be the executable the agent is named after, not merely
    # something executable: a plist pointing at /bin/ls would otherwise pass.
    prog=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$out")
    [ "$prog" = "$REPO_DIR/bin/${label#local.}" ]
    [ -x "$prog" ]
    leftovers=$(grep -c '__DOTFILES__' "$out") || leftovers=0
    [ "$leftovers" -eq 0 ]
  done < <(agent_plists)
}

@test "every user LaunchAgent label is prefixed local." {
  # Structural, so the rule holds without naming what it excludes: a label
  # carrying a person or a domain fails on the prefix alone.
  offenders=0
  while IFS= read -r plist; do
    label=$(/usr/libexec/PlistBuddy -c 'Print :Label' "$plist")
    case "$label" in
      local.*) : ;;
      *) echo "NOT local.: $label"; offenders=$((offenders + 1)) ;;
    esac
    base=$(basename "$plist" .plist)
    [ "$base" = "$label" ] || { echo "FILENAME != LABEL: $plist"; offenders=$((offenders + 1)); }
  done < <(agent_plists)
  [ "$offenders" -eq 0 ]
}

@test "tracked files carry no account name" {
  # The name is read from the running account rather than written here: spelling
  # it out in the assertion would put back the very string being excluded.
  me=$(id -un)
  # Too short to grep for without matching ordinary words.
  [ "${#me}" -ge 4 ] || skip "account name too short to search for safely"
  # The length guard is not enough on CI, whose account is named after an
  # ordinary English word the repo uses in prose ("CI runners", "the runner
  # drives bats"). A bare name can only be searched for on a developer
  # account; the path-shape test below is the one that still holds on CI.
  if [ -n "${CI:-}" ]; then skip "the CI account name is an ordinary word"; fi
  hits=$(git grep -l -i -- "$me" 2>/dev/null | grep -c .) || hits=0
  if [ "$hits" -ne 0 ]; then git grep -l -i -- "$me" 2>/dev/null; fi
  [ "$hits" -eq 0 ]
}

@test "tracked files carry no home directory path" {
  # The shape that actually leaks: editors and tools write /Users/<account>/...
  # into settings and configs. A path prefix cannot collide with prose the way
  # a bare account name can, so this runs everywhere, CI included.
  me=$(id -un)
  hits=$(git grep -l -i -- "/Users/$me" 2>/dev/null | grep -c .) || hits=0
  if [ "$hits" -ne 0 ]; then git grep -l -i -- "/Users/$me" 2>/dev/null; fi
  [ "$hits" -eq 0 ]
}
