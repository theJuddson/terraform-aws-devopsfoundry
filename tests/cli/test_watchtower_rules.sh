# shellcheck shell=bash
# The watchtower module's host script that installs changed alarm rules, run from its template.

# rules_host <check_rules: on|off>: the script with its template filled in, its paths moved under $TMP, the
# current rules "old" and SSM answering "new".
rules_host() {
  mkdir -p "$TMP/etc" "$TMP/sbin"
  echo old > "$TMP/etc/rules.yaml"
  awk -v check="$1" '
    /^cat > \/usr\/local\/sbin\/watchtower-rules <</ { on = 1; next }
    on && /^EOF$/ { exit }
    on && /^%\{ if check_rules ~\}$/ { block = 1; next }
    on && /^%\{ endif ~\}$/ { block = 0; next }
    on && !(block && check == "off")
  ' "$REPO/modules/watchtower/user-data.sh.tftpl" |
    sed -e 's/[$]{region}/us-east-1/g' -e 's|[$]{rules_parameter}|/watchtower/demo/rules|g' \
      -e "s|/etc/watchtower|$TMP/etc|g" -e "s|/usr/local/bin/watchtower|$TMP/sbin/watchtower|g" > "$TMP/rules.sh"
  grep -q 'get-parameter' "$TMP/rules.sh" || fail "could not read the script from the template"
  ! grep -qE '%[{]|[$][{]' "$TMP/rules.sh" || fail "template left in the script: $(grep -E '%[{]|[$][{]' "$TMP/rules.sh")"
  echo new | gzip | base64 > "$TMP/parameter"
  stub aws "cat '$TMP/parameter'"
  stub systemctl 'exit 0'
  stub timeout 'shift; exec "$@"'
  stub sha256sum 'echo 0123456789abcdef'
}

# collector <body>: the installed watchtower command.
collector() {
  stub watchtower "$1"
  mv "$STUBS/watchtower" "$TMP/sbin/watchtower"
}

run_rules() { code=0; out=$(bash "$TMP/rules.sh" 2>&1) || code=$?; }

assert_rules() { [[ "$(cat "$TMP/etc/rules.yaml")" == "$1" ]] || fail "rules are '$(cat "$TMP/etc/rules.yaml")', want '$1'; output: $out"; }

t_accepted_rules_are_installed_after_the_check() {
  rules_host on
  collector '[[ "$1" == --check-rules && "$(cat "$2")" == new ]] || exit 1; echo "ok: 1 rule"'
  run_rules
  [[ $code == 0 ]] || fail "exit $code: $out"
  assert_rules new
  assert_before "^watchtower --check-rules" "^systemctl restart watchtower.service"
}

t_refused_rules_are_not_installed() {
  rules_host on
  collector 'echo "watchtower: rules refused: rule \"a\": needs after" >&2; exit 1'
  run_rules
  [[ $code == 1 ]] || fail "exit $code, want 1, so the unit shows as failed"
  assert_rules old
  assert_not_called "restart"
  assert_contains "$out" 'rule "a": needs after'
  assert_contains "$out" "keeping the current ones"
}

# Go exits 2 on a panic too, so the status alone doesn't mean the release can't check.
t_a_check_that_crashes_or_hangs_is_a_refusal() {
  local status
  for status in 2 124 139; do
    rules_host on
    collector "echo 'panic: boom' >&2; exit $status"
    run_rules
    [[ $code == 1 ]] || fail "check exited $status: script exit $code, want 1"
    assert_rules old
  done
  assert_not_called "restart"
}

t_a_release_that_cannot_check_installs_as_before() {
  rules_host on
  collector 'echo "flag provided but not defined: -check-rules" >&2; echo "Usage of watchtower:" >&2; exit 2'
  run_rules
  [[ $code == 0 ]] || fail "exit $code: $out"
  assert_rules new
  assert_called "^systemctl restart watchtower.service"
  assert_contains "$out" "cannot check rules"
  assert_not_contains "$out" "Usage of"
}

# The first fetch at boot comes before install.sh, when there is no collector to ask and nothing to keep.
t_first_boot_installs_without_a_collector() {
  rules_host on
  rm "$TMP/etc/rules.yaml"
  stub systemctl '[[ "$1" != is-enabled ]]'
  run_rules
  [[ $code == 0 ]] || fail "exit $code: $out"
  assert_rules new
  assert_not_called "restart"
}

t_unchanged_rules_do_nothing() {
  rules_host on
  echo new > "$TMP/etc/rules.yaml"
  collector 'exit 1'
  run_rules
  [[ $code == 0 ]] || fail "exit $code: $out"
  assert_not_called "^(watchtower|systemctl) "
}

t_without_check_rules_nothing_is_checked() {
  rules_host off
  collector 'exit 1'
  run_rules
  [[ $code == 0 ]] || fail "exit $code: $out"
  assert_rules new
  assert_not_called "^watchtower "
  assert_called "^systemctl restart watchtower.service"
}
