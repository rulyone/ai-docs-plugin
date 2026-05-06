#!/usr/bin/env bats

load ../../helpers

setup() {
  setup_tmp_test_dir
  SCRIPT="$(plugin_script skills/publish/scripts/publish.sh)"
}
teardown() { teardown_tmp_test_dir; }

# Stub bypasses jq, so the GET-sha call (which uses --jq '.sha') receives an
# empty stdout when the file does not exist remotely. The script captures that
# into EXISTING_SHA="" and PUTs without sha.
@test "PUT without sha when remote does not have file (= create)" {
  echo "<html>x</html>" > q2.html
  stub_bin gh $'#!/bin/bash
# Detect PUT: the script passes "-X PUT" on writes.
IS_PUT=0
for a in "$@"; do
  if [[ "$a" == "PUT" ]]; then IS_PUT=1; break; fi
done
if [[ $IS_PUT -eq 0 ]]; then
  # GET sha call. File does not exist → emit empty (post-jq for missing field).
  echo ""
  exit 0
fi
# PUT call — fail if any sha=... field was passed (= update path, not create).
for a in "$@"; do
  if [[ "$a" == sha=* ]]; then
    echo "unexpected sha on create" >&2
    exit 1
  fi
done
exit 0
'
  run "$SCRIPT" --repo alice/ai-docs --src q2.html --dest decks/2026-05-03/q2.html --message "Add q2"
  [ "$status" -eq 0 ]
}

@test "PUT with sha when remote has the file (= update)" {
  echo "<html>x</html>" > q2.html
  stub_bin gh $'#!/bin/bash
IS_PUT=0
for a in "$@"; do
  if [[ "$a" == "PUT" ]]; then IS_PUT=1; break; fi
done
if [[ $IS_PUT -eq 0 ]]; then
  echo "deadbeef"
  exit 0
fi
for a in "$@"; do
  if [[ "$a" == "sha=deadbeef" ]]; then exit 0; fi
done
echo "missing sha on update" >&2
exit 1
'
  run "$SCRIPT" --repo alice/ai-docs --src q2.html --dest decks/2026-05-03/q2.html --message "Update q2"
  [ "$status" -eq 0 ]
}

@test "fails when src file does not exist" {
  run "$SCRIPT" --repo alice/ai-docs --src nope.html --dest decks/x.html --message "x"
  [ "$status" -ne 0 ]
}

@test "fails on missing args" {
  run "$SCRIPT" --repo alice/ai-docs --src q2.html
  [ "$status" -ne 0 ]
}
