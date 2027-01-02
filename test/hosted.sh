#!/bin/bash
# Tests for the hosted commands (login, status, use, approvals, logs, logout) and
# for getting the image through VOLENT, against a fake Control over HTTPS.
#   test/hosted.sh WORKDIR [DISTDIR]
# DISTDIR (optional) holds one signed volent-*.manifest, its .sig and .qcow2: then
# the happy-path download is checked too. Boots nothing. Uses port 18944.
set -u
T=${1:?work dir}; DIST=${2:-}
[ -n "$DIST" ] && DIST=$(cd "$DIST" && pwd)
rm -rf "$T"; mkdir -p "$T/fakebin" "$T/home"; T=$(cd "$T" && pwd) && cd "$T" || exit 2
HERE=$(cd "$(dirname "$0")" && pwd)
PORT=18944
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 2 -subj /CN=localhost \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1
export T PORT DIST
python3 "$HERE/fake_control.py" > srv.log 2>&1 &
SRV=$!; trap 'kill $SRV 2>/dev/null' EXIT; sleep 1
# Anything that would install packages or services records itself instead.
for b in systemctl omarchy-pkg-add qemu-system-x86_64 xdg-open; do
  printf '#!/bin/sh\necho "%s $*" >> %s/forbidden.log\n' "$b" "$T" > "$T/fakebin/$b"; chmod +x "$T/fakebin/$b"
done
export PATH="$T/fakebin:$PATH" HOME=$T/home XDG_CONFIG_HOME=$T/home/.config XDG_STATE_HOME=$T/home/.local/state
export VOLENT_IMAGES_DIR=$T/images CURL_CA_BUNDLE=$T/cert.pem VOLENT_NO_BROWSER=1 VOLENT_NO_LINK=1
export VOLENT_CONTROL_URL=https://localhost:$PORT
unset WAYLAND_DISPLAY DISPLAY
V=$HERE/../bin/volent
C=$XDG_CONFIG_HOME/volent
TOKEN="tok_$(printf 'a1b2c3d4%.0s' 1 2 3 4 5)"
pass=0; fail=0
ok() { echo "PASS  $1"; pass=$((pass+1)); }
bad() { echo "FAIL  $1"; fail=$((fail+1)); }
mode() { printf '%s\n' "$1" > "$T/mode"; }

echo "== 1 signed out"
$V status --json > s0.json && [ "$(jq -r .signed_in s0.json)" = false ] && [ "$(jq -r .local.state s0.json)" = down ] \
  && ok "status --json says signed out" || { bad "signed out json"; cat s0.json; }

echo "== 2 login: code, pending, then signed in"
$V login > l.out 2>&1 </dev/null; rc=$?
[ $rc -eq 0 ] && grep -q "ABCD-EFGH" l.out && grep -q "signed in as pat@example.com" l.out && ok "login completes after pending" || { bad "login"; tail -5 l.out; }
grep -q "$TOKEN" l.out && bad "token printed" || ok "token never printed"
[ "$(stat -c %a "$C/token" 2>/dev/null || stat -f %Lp "$C/token")" = 600 ] && [ "$(stat -c %a "$C" 2>/dev/null || stat -f %Lp "$C")" = 700 ] \
  && ok "token file 600, folder 700" || bad "file modes"
[ "$(cat "$C/token")" = "$TOKEN" ] && [ "$(cat "$C/control")" = "$VOLENT_CONTROL_URL" ] && ok "token and control saved" || bad "saved files"
grep -q "login/start auth=no" requests.log && grep -q "ua=volent-omarchy/" requests.log && ok "sign-in start sends no token, names the client" || bad "start request"

echo "== 3 status, use, approvals, logs"
$V status --json > s1.json
[ "$(jq -r '.signed_in, .current, .approvals_waiting, (.volaries|length), .email' s1.json | tr '\n' ' ')" = "true alpha 1 2 pat@example.com " ] \
  && ok "status --json: account, current, approvals count" || { bad "status json"; cat s1.json; }
$V status > s1.txt 2>&1 && grep -q "alpha" s1.txt && grep -q "1 waiting for your OK" s1.txt && ok "status in words" || { bad "status words"; cat s1.txt; }
$V use beta >/dev/null && [ "$($V status --json | jq -r .current)" = beta ] && ok "use picks the volary" || bad "use"
$V use nope >/dev/null 2>&1 && bad "use of an unknown volary" || ok "use refuses an unknown volary"
$V use alpha >/dev/null
$V approvals > a.out 2>&1 && grep -q "pay wants to send to api.stripe.com" a.out && ok "approvals listed" || { bad "approvals"; cat a.out; }
grep -q $'\x1b' a.out && bad "terminal escape from the network printed" || ok "control characters from the network dropped"
$V logs > g.out 2>&1 && grep -q "waiting_approval" g.out && grep -q "charge" g.out && ok "agent steps shown" || { bad "logs"; cat g.out; }

echo "== 4 the token is not in any program's arguments"
mode slow; $V status --json > /dev/null & P=$!; sleep 1
ps -eo args | grep -v grep | grep -q "$TOKEN" && bad "token visible in ps" || ok "token absent from ps during a call"
wait $P; mode ""

echo "== 4b user curl config cannot trace the token or weaken TLS"
printf 'trace-ascii %s/curl.trace\ninsecure\nlocation-trusted\n' "$T" > "$HOME/.curlrc"
$V status --json > s4b.json && [ "$(jq -r .signed_in s4b.json)" = true ] \
  && [ ! -e "$T/curl.trace" ] && ok "curlrc tracing ignored; signed-in status still works" || { bad "curlrc ignored"; cat s4b.json; ls -l "$T/curl.trace" 2>/dev/null; }
unset CURL_CA_BUNDLE
$V status --json > s4c.json 2>/dev/null
[ "$(jq -r '.error // empty' s4c.json 2>/dev/null)" = unreachable ] && ok "TLS verification stays on even if curlrc says insecure" || { bad "tls verify"; cat s4c.json; }
export CURL_CA_BUNDLE=$T/cert.pem
rm -f "$HOME/.curlrc" "$T/curl.trace"

echo "== 5 the token goes only to the Control that issued it"
: > requests.log
VOLENT_CONTROL_URL=https://127.0.0.1:$PORT $V status --json > s2.json
[ "$(jq -r .signed_in s2.json)" = false ] && ! grep -q "auth=yes" requests.log && ok "another Control gets no token" || bad "token to another Control"
VOLENT_CONTROL_URL=http://example.com $V status --json > /dev/null 2>&1 && bad "plain http accepted" || ok "plain http (not localhost) refused"

echo "== 6 images: through VOLENT, verified, never a sign-in on the redirect"
mode badsig; : > requests.log
$V fetch --yes > f1.out 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q "SIGNATURE DOES NOT VERIFY\|not base64" f1.out && [ ! -e "$T/images/volent" ] && ok "bad signature refused, nothing kept" || { bad "bad sig"; tail -4 f1.out; }
grep -q "images/stable auth=yes" requests.log && ok "signed in: image request carries the sign-in" || bad "image auth"
mode images_blocked
$V fetch --yes > f2.out 2>&1 && bad "blocked fetch succeeded" || { grep -q "not available for this account" f2.out && ok "blocked account told plainly" || { bad "blocked"; cat f2.out; }; }
mode ""
[ "$(grep -c 'github.com/vinpatel/omarchy-volent/releases' "$HERE/../bin/volent")" = 1 ] \
  && grep -q '^PREVIEW_URL="${VOLENT_PREVIEW_URL:-https://github.com/vinpatel/omarchy-volent/releases/download/preview}"' "$HERE/../bin/volent" \
  && ok "one public download address: the signed release fallback, https (test/fallback.sh)" || bad "public download address"
if [ -n "$DIST" ]; then
  : > requests.log
  $V fetch --yes > f3.out 2>&1 && ls "$T"/images/volent/*.qcow2 >/dev/null 2>&1 && ok "download verified and kept" || { bad "happy fetch"; tail -5 f3.out; }
  grep "/store/" requests.log | grep -q "auth=no" && ! grep "/store/" requests.log | grep -q "auth=yes" && ok "redirect target got no sign-in" || { bad "auth on redirect"; cat requests.log; }
  $V fetch --yes > f4.out 2>&1 && grep -q "already have" f4.out && ok "second fetch is a no-op" || { bad "no-op"; tail -3 f4.out; }
  rm -rf "$T/images"; mv "$C" "$C.keep"
  $V fetch --yes > f5.out 2>&1 && grep -q "images/stable auth=no" requests.log && ok "no account needed for the image" || { bad "anonymous fetch"; tail -3 f5.out; }
  mv "$C.keep" "$C"
  rm -rf "$T/images"; mkdir -p "$T/images"; echo 99.0.0 > "$T/images/.image-version"
  $V fetch --yes > f6.out 2>&1 && bad "rollback taken" || { grep -q "older than 99.0.0" f6.out && ok "older signed image refused" || { bad "rollback"; tail -3 f6.out; }; }
  VOLENT_ALLOW_OLDER=1 $V fetch --yes > /dev/null 2>&1 && ok "older image only with VOLENT_ALLOW_OLDER" || bad "rollback override"
  rm -rf "$T/images"
  $V fetch < /dev/null > f7.out 2>&1 && bad "fetch without --yes in a script" || { grep -q "fetch --yes" f7.out && [ ! -e "$T/images/volent" ] && ok "no unseen download without --yes" || { bad "no --yes"; tail -3 f7.out; }; }
  # A disk changed after signing: served from a tampered copy.
  mkdir -p "$T/dist2"; cp "$DIST"/* "$T/dist2/"; Q=$(ls "$T"/dist2/*.qcow2); printf 'X' | dd of="$Q" bs=1 seek=4096 conv=notrunc 2>/dev/null
  kill $SRV; sleep 0.5; DIST=$T/dist2 python3 "$HERE/fake_control.py" > srv.log 2>&1 & SRV=$!; sleep 1
  $V fetch --yes > f8.out 2>&1 && bad "tampered disk kept" || { grep -q "DOES NOT MATCH" f8.out && [ ! -e "$T/images/volent" ] && ok "tampered disk refused, nothing kept" || { bad "tampered disk"; tail -4 f8.out; }; }
  kill $SRV; sleep 0.5; python3 "$HERE/fake_control.py" > srv.log 2>&1 & SRV=$!; sleep 1
fi

echo "== 7 link with the sign-in: no second code"
XDG_STATE_HOME=$T/home/.local/state $V link > k.out 2>&1
[ -s "$T/home/.local/state/volent/link" ] && grep -q "linked as acer" k.out && ! grep -q "Open " k.out && ok "linked with the sign-in" || { bad "link"; cat k.out; }
[ "$(stat -c %a "$T/home/.local/state/volent/link" 2>/dev/null || stat -f %Lp "$T/home/.local/state/volent/link")" = 600 ] && ok "link token 600" || bad "link token mode"
$V unlink >/dev/null 2>&1; pkill -f "$V agent" 2>/dev/null

echo "== 8 revoked: signed out, files gone"
mode revoked
[ "$($V status --json | jq -r .signed_in)" = false ] && [ ! -e "$C/token" ] && ok "401 means signed out; token removed" || bad "revoked"
mode ""

echo "== 9 logout"
$V login >/dev/null 2>&1 </dev/null; : > requests.log
$V logout > o.out 2>&1 && grep -q "DELETE .* /api/v1/session auth=yes" requests.log && [ ! -e "$C/token" ] && ok "logout revokes and forgets" || { bad "logout"; cat o.out requests.log; }

echo "== 10 hosted mode installs nothing"
[ ! -s "$T/forbidden.log" ] && ok "no systemctl, package install, QEMU or browser call" || { bad "forbidden calls"; cat "$T/forbidden.log"; }
[ ! -e "$XDG_CONFIG_HOME/systemd" ] && ok "no user service written" || bad "user service written"

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
