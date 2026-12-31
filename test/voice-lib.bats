#!/usr/bin/env bats
# test/voice-lib.bats — the shared voice helpers must be the single definition.

load "helpers/common"

# The scripts that source bin/lib/voice.sh. Scans below assert on this list
# rather than on all of bin/, so an unrelated script that happens to grep for a
# voice process does not read as an offender.
VOICE_SCRIPTS="voice-switch voice-toggle voice-out handy-warm secure-input-watch ai-format"

voice_script_paths() {
  for name in $VOICE_SCRIPTS; do printf '%s\n' "$REPO_DIR/bin/$name"; done
}

@test "every voice script is where the scans expect it" {
  # Positive control: a wrong path here would make the grep scans below find
  # nothing and pass for the wrong reason.
  found=$(voice_script_paths | xargs ls | wc -l | tr -d ' ')
  [ "$found" -eq 6 ]
}

@test "the handy settings path is written exactly once, in the lib" {
  [ "$(grep -cF 'com.pais.handy/settings_store.json' "$REPO_DIR/bin/lib/voice.sh")" -eq 1 ]
  offenders=$(voice_script_paths | xargs grep -lF 'com.pais.handy' | wc -l | tr -d ' ')
  [ "$offenders" -eq 0 ]
}

@test "the pgrep binary is named exactly once, in the lib" {
  [ "$(grep -cF '/usr/bin/pgrep' "$REPO_DIR/bin/lib/voice.sh")" -eq 1 ]
  offenders=$(voice_script_paths | xargs grep -l 'pgrep' | wc -l | tr -d ' ')
  [ "$offenders" -eq 0 ]
}

@test "handy_running reports true when the process check succeeds" {
  make_tmpdir
  printf '#!/bin/bash\nexit 0\n' > "$TEST_TMPDIR/pgrep"
  chmod +x "$TEST_TMPDIR/pgrep"
  run bash -c "PGREP_BIN='$TEST_TMPDIR/pgrep'; . '$REPO_DIR/bin/lib/voice.sh'; handy_running && echo YES"
  [ "$output" = "YES" ]
  rm -rf "$TEST_TMPDIR"
}

@test "handy_running reports false when the process is absent" {
  make_tmpdir
  printf '#!/bin/bash\nexit 1\n' > "$TEST_TMPDIR/pgrep"
  chmod +x "$TEST_TMPDIR/pgrep"
  run bash -c "PGREP_BIN='$TEST_TMPDIR/pgrep'; . '$REPO_DIR/bin/lib/voice.sh'; handy_running || echo NO"
  [ "$output" = "NO" ]
  rm -rf "$TEST_TMPDIR"
}

@test "pgrep defaults to the absolute path for the minimal launchd env" {
  run bash -c ". '$REPO_DIR/bin/lib/voice.sh'; printf '%s' \"\$PGREP_BIN\""
  [ "$output" = "/usr/bin/pgrep" ]
}

@test "the lib refuses to build the settings path from an empty HOME" {
  # Without this, HANDY_SETTINGS becomes /Library/... and bin/handy-warm reads
  # the miss as "Handy has not written settings yet".
  # Not `run`: a sourced ${HOME:?} aborts the shell with 127, which `run`
  # reports as a command-not-found warning.
  status=0
  out=$(env -u HOME bash -c ". '$REPO_DIR/bin/lib/voice.sh'" 2>&1) || status=$?
  [ "$status" -ne 0 ]
  printf '%s' "$out" | grep -qF 'HOME is not set'
}

@test "the voice lib is tracked by git" {
  # Every voice script sources it; an untracked copy breaks a fresh clone.
  git -C "$REPO_DIR" ls-files --error-unmatch bin/lib/voice.sh
}

@test "the lib is POSIX-sourceable from both bash and zsh" {
  run bash -c ". '$REPO_DIR/bin/lib/voice.sh' && echo OK"
  [ "$output" = "OK" ]
  run zsh -c ". '$REPO_DIR/bin/lib/voice.sh' && echo OK"
  [ "$output" = "OK" ]
}

# Replace, not prepend: an inherited PATH is what can carry the working
# directory into a script Karabiner starts with a minimal environment.
@test "ensure_launchd_path drops the inherited PATH" {
  run bash -c "PATH=/sentinel-dir:\$PATH; . '$REPO_DIR/bin/lib/voice.sh'; ensure_launchd_path; printf '%s' \"\$PATH\""
  [ "$output" = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" ]
}

# Every binary the voice scripts call has to be inside that PATH, or replacing it
# breaks voice input with nothing to show for it.
@test "the binaries the voice scripts call are inside the launchd PATH" {
  # claude arrives as a cask, and install.zsh drops cask lines on CI, so it is
  # absent there by design. Everything else is a formula or ships with macOS.
  bins="herdr jq say afplay osascript pgrep pbpaste pbcopy"
  [ -z "$CI" ] && bins="claude $bins"
  missing=0
  for b in $bins; do
    found=0
    for d in /opt/homebrew/bin /usr/local/bin /usr/bin /bin; do
      [ -x "$d/$b" ] && found=1
    done
    if [ "$found" -eq 0 ]; then echo "OUTSIDE: $b"; missing=$((missing + 1)); fi
  done
  [ "$missing" -eq 0 ]
}

# A lib that cannot be sourced must be reported as such, not as "Handy is not
# running" and not as whatever unrelated warning reached stderr.
@test "handy-warm reports a broken lib, and ignores unrelated stderr" {
  make_tmpdir
  mkdir -p "$TEST_TMPDIR/bin/lib"
  cp "$REPO_DIR/bin/handy-warm" "$TEST_TMPDIR/bin/"
  printf 'if then fi\n' > "$TEST_TMPDIR/bin/lib/voice.sh"
  run bash -c "cd '$TEST_TMPDIR' && python3 bin/handy-warm 2>&1"
  printf '%s' "$output" | grep -qF 'cannot source'
  printf 'echo "unrelated warning" >&2\nHANDY_SETTINGS=/nonexistent\nhandy_running() { return 1; }\n' \
    > "$TEST_TMPDIR/bin/lib/voice.sh"
  run bash -c "cd '$TEST_TMPDIR' && python3 bin/handy-warm 2>&1"
  quiet=$(printf '%s' "$output" | grep -cF 'cannot source') || quiet=0
  [ "$quiet" -eq 0 ]
  rm -rf "$TEST_TMPDIR"
}

# The prefix only hits the cache when it matches what Handy sends: one user
# message, up to the transcript, on the endpoint the local server has.
@test "handy-warm sends Handy's own prompt as one user message" {
  make_tmpdir
  mkdir -p "$TEST_TMPDIR/bin/lib"
  cp "$REPO_DIR/bin/handy-warm" "$TEST_TMPDIR/bin/"
  printf 'HANDY_SETTINGS="%s"\nhandy_running() { return 0; }\n' "$TEST_TMPDIR/s.json" > "$TEST_TMPDIR/bin/lib/voice.sh"
  printf '%s' '{"settings":{"post_process_enabled":true,"post_process_provider_id":"custom","post_process_models":{"custom":"m"},"post_process_selected_prompt_id":"p","post_process_prompts":[{"id":"p","prompt":"tidy: ${output}"}]}}' > "$TEST_TMPDIR/s.json"
  run python3 - "$TEST_TMPDIR/bin/handy-warm" <<'PY'
import http.server, json, os, subprocess, sys, threading
got = []
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        got.append((self.path, json.loads(self.rfile.read(int(self.headers["Content-Length"])))))
        self.send_response(200); self.end_headers(); self.wfile.write(b"{}")
    def log_message(self, *a): pass
srv = http.server.HTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
env = {**os.environ, "HANDY_WARM_SERVER": f"http://127.0.0.1:{srv.server_port}"}
subprocess.run([sys.executable, sys.argv[1]], env=env, check=True, stdout=subprocess.DEVNULL)
path, body = got[0]
assert len(got) == 1 and path == "/v1/chat/completions", got
assert body["messages"] == [{"role": "user", "content": "tidy: "}] and body["max_tokens"] == 1, body
print("shape ok")
PY
  [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -qF 'shape ok'
  rm -rf "$TEST_TMPDIR"
}

# %/* leaves the filename when a script is invoked without a slash, which would
# send the source at <name>/lib/voice.sh.
# Run the real script, not a copy of its idiom: an inline re-implementation stays
# green after the script itself regresses. A stub lib rather than the real one --
# both branches of voice-toggle have a side effect (launching Handy, toggling its
# recording), so the real lib cannot be used here.
@test "the lib resolves when a script is invoked without a slash" {
  make_tmpdir
  mkdir -p "$TEST_TMPDIR/lib"
  cp "$REPO_DIR/bin/voice-toggle" "$TEST_TMPDIR/"
  printf 'handy_running() { return 0; }\nHANDY_BIN=/usr/bin/true\n' \
    > "$TEST_TMPDIR/lib/voice.sh"
  run bash -c "cd '$TEST_TMPDIR' && bash voice-toggle 2>&1"
  notfound=$(printf '%s' "$output" | grep -cF 'lib/voice.sh') || notfound=0
  [ "$notfound" -eq 0 ]
  rm -rf "$TEST_TMPDIR"
}
