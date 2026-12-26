#!/bin/bash
# Tests for getting the image when VOLENT (Control) has none to offer: the
# public signed release is asked instead, and checked exactly the same way.
#   test/fallback.sh WORKDIR DISTDIR
# DISTDIR holds one signed volent-*.manifest, its .sig and its .qcow2 (for
# example the files of the repo's `preview` release). A fake Control over HTTPS
# serves both the image API and a stand-in for the release under /release/.
# With KVM and QEMU, the last part boots the fetched image from the default
# folder under ~/.local. Uses ports 18945 and 47990-47999. Run it with an
# absolute script path.
set -u
T=${1:?work dir}; DIST=${2:?dist dir}
DIST=$(cd "$DIST" && pwd)
rm -rf "$T"; mkdir -p "$T/fakebin" "$T/home"; T=$(cd "$T" && pwd) && cd "$T" || exit 2
HERE=$(cd "$(dirname "$0")" && pwd)
PORT=18945
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 2 -subj /CN=localhost \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1
export T PORT DIST
SRV=""
serve() { # serve [RELEASE_DIST]
  [ -n "$SRV" ] && { kill "$SRV" 2>/dev/null; wait "$SRV" 2>/dev/null; }
  RELEASE_DIST=${1:-$DIST} python3 "$HERE/fake_control.py" > srv.log 2>&1 & SRV=$!
  sleep 1
}
serve
V=$HERE/../bin/volent
trap 'kill $SRV 2>/dev/null; $V down >/dev/null 2>&1' EXIT
for b in systemctl omarchy-pkg-add xdg-open; do
  printf '#!/bin/sh\necho "%s $*" >> %s/forbidden.log\n' "$b" "$T" > "$T/fakebin/$b"; chmod +x "$T/fakebin/$b"
done
export PATH="$T/fakebin:$PATH" HOME=$T/home XDG_CONFIG_HOME=$T/home/.config XDG_STATE_HOME=$T/home/.local/state
export VOLENT_IMAGES_DIR=$T/images CURL_CA_BUNDLE=$T/cert.pem VOLENT_NO_BROWSER=1 VOLENT_NO_LINK=1
export VOLENT_CONTROL_URL=https://localhost:$PORT VOLENT_PREVIEW_URL=https://localhost:$PORT/release
export VOLENT_PORT=47990
unset WAYLAND_DISPLAY DISPLAY
C=$XDG_CONFIG_HOME/volent
B=$(basename "$(ls "$DIST"/*.manifest | head -n 1)" .manifest)
WANT_VERSION=$(sed -n 's/^version=//p' "$DIST/$B.manifest" | head -n 1)
PROV=$(sed -n 's/^sb_key_provenance=//p' "$DIST/$B.manifest" | head -n 1)
CHAN=$(sed -n 's/^channel=//p' "$DIST/$B.manifest" | head -n 1)
pass=0; fail=0
ok() { echo "PASS  $1"; pass=$((pass+1)); }
bad() { echo "FAIL  $1"; fail=$((fail+1)); }
mode() { printf '%s\n' "$1" > "$T/mode"; }
has() { grep -qF -- "$2" "$1"; }
reset() { rm -rf "$T/images"; : > requests.log; }

echo "== 0 signed in (so we can check the sign-in never goes to the release)"
$V login > l.out 2>&1 </dev/null && [ -s "$C/token" ] && ok "signed in to the fake Control" || { bad "login"; tail -3 l.out; }

echo "== 1 Control answers 503 (no published image): the release is used, verified, kept"
mode img503; reset
$V fetch --yes > f1.out 2>&1; rc=$?
[ $rc -eq 0 ] && [ -f "$T/images/volent/$B.qcow2" ] && has f1.out "asking the public signed release" \
  && has f1.out "manifest signature verifies against the pinned VOLENT key" && has f1.out "-- verified" \
  && has f1.out "got it from the public signed release" && ok "503 -> release fallback, verified and kept" || { bad "503 fallback (exit $rc)"; tail -8 f1.out; }
[ "$(cat "$T/images/.image-version")" = "$WANT_VERSION" ] && ok "version $WANT_VERSION recorded" || bad "version recorded"
grep -q "images/stable auth=yes" requests.log && ok "Control was asked first, with the sign-in" || bad "Control not asked first"
grep "/release/" requests.log | grep -q "auth=no" && ! grep "/release/" requests.log | grep -q "auth=yes" \
  && ok "the release got no sign-in" || { bad "sign-in sent to the release"; grep /release/ requests.log; }
if [ "$CHAN" != release ] || [ "${PROV#dev}" != "$PROV" ]; then
  has f1.out "PREVIEW, dev-signed" && ok "dev-signed image labelled 'PREVIEW, dev-signed' ($CHAN, $PROV)" || { bad "dev label"; cat f1.out; }
  $V verify > v1.out 2>&1 && has v1.out "[PREVIEW, dev-signed]" && has v1.out "PREVIEW, dev-signed: this image" \
    && ok "verify says PREVIEW, dev-signed too" || { bad "verify dev label"; cat v1.out; }
fi
ls -a "$T/images" | grep -q incoming && bad "staging dir left behind" || ok "no staging dir left"

echo "== 2 the other ways Control can have nothing: 404, 500, no manifest, no answer"
for m in img404 img500 nomanifest; do
  mode $m; reset
  $V fetch --yes > f2$m.out 2>&1 && [ -f "$T/images/volent/$B.qcow2" ] && grep -q "/release/$B.qcow2" requests.log \
    && ok "$m -> release fallback" || { bad "$m fallback"; tail -5 f2$m.out; }
done
mode ""; reset
VOLENT_CONTROL_URL=https://localhost:1 $V fetch --yes > f2u.out 2>&1 && [ -f "$T/images/volent/$B.qcow2" ] && has f2u.out "it did not answer" \
  && ok "Control unreachable -> release fallback" || { bad "unreachable fallback"; tail -5 f2u.out; }
grep -q "auth=yes" requests.log && bad "a sign-in went somewhere when Control was unreachable" || ok "no sign-in sent anywhere (token is for another address)"

echo "== 3 a blocked account gets no fallback"
mode images_blocked; reset
$V fetch --yes > f3.out 2>&1 && bad "blocked fetch succeeded" || { has f3.out "not available for this account" && ! grep -q "/release/" requests.log \
  && ok "403 blocked: refused, release not asked" || { bad "blocked"; cat f3.out; }; }

echo "== 4 a release whose signature does not verify is refused"
mode img503; reset
mkdir -p "$T/bad"; cp "$DIST/$B.manifest" "$DIST/$B.manifest.sig" "$T/bad/"; ln -s "$DIST/$B.qcow2" "$T/bad/$B.qcow2"
sed -i 's/^version=.*/version=99.9.9/' "$T/bad/$B.manifest"
serve "$T/bad"
$V fetch --yes > f4.out 2>&1 && bad "bad signature accepted" || { has f4.out "SIGNATURE DOES NOT VERIFY" && [ ! -e "$T/images/volent" ] \
  && ! grep -q "/release/$B.qcow2" requests.log && ok "changed manifest refused before any disk download, nothing kept" || { bad "bad sig"; tail -5 f4.out; }; }

echo "== 5 a release disk that does not match the signed manifest is refused"
reset; rm -rf "$T/bad2"; mkdir -p "$T/bad2"; cp "$DIST/$B.manifest" "$DIST/$B.manifest.sig" "$T/bad2/"; cp --reflink=auto "$DIST/$B.qcow2" "$T/bad2/"
printf 'X' | dd of="$T/bad2/$B.qcow2" bs=1 seek=4096 conv=notrunc 2>/dev/null
serve "$T/bad2"
$V fetch --yes > f5.out 2>&1 && bad "tampered disk kept" || { has f5.out "DOES NOT MATCH" && [ ! -e "$T/images/volent" ] \
  && ok "tampered disk refused, nothing kept" || { bad "tampered disk"; tail -5 f5.out; }; }
rm -rf "$T/bad2"; serve

echo "== 6 the release must be HTTPS"
reset
VOLENT_PREVIEW_URL=http://localhost:$PORT/release $V fetch --yes > f6.out 2>&1 && bad "http release accepted" \
  || { has f6.out "must be https://" && ! grep -q "/release/" requests.log && ok "http:// release refused, not contacted" || { bad "http release"; cat f6.out; }; }

echo "== 7 neither source has an image: a plain message, nothing kept"
reset
VOLENT_PREVIEW_URL=https://localhost:1/release $V fetch --yes > f7.out 2>&1; rc=$?
[ $rc -ne 0 ] && has f7.out "No verified VOLENT image is available right now" && has f7.out "Nothing was downloaded or started" \
  && has f7.out 'from $29/month' && [ ! -e "$T/images/volent" ] && ok "clear message, prices right, nothing kept" || { bad "no source (exit $rc)"; cat f7.out; }

echo "== 8 an older image from the release is refused"
reset; mkdir -p "$T/images"; echo 99.0.0 > "$T/images/.image-version"
$V fetch --yes > f8.out 2>&1 && bad "rollback taken" || { has f8.out "older than 99.0.0" && ok "older signed image refused" || { bad "rollback"; tail -3 f8.out; }; }

echo "== 9 the bar's status works signed out, with no network call"
mv "$C" "$C.keep"; : > requests.log
$V status --json > s9.json; rc=$?
[ $rc -eq 0 ] && [ "$(jq -r '.signed_in, .local.state, .approvals_waiting' s9.json | tr '\n' ' ')" = "false down 0 " ] \
  && [ ! -s requests.log ] && ok "status --json signed out: $(tr -d '\n' < s9.json | cut -c1-90)" || { bad "signed-out json (exit $rc)"; cat s9.json requests.log; }
mv "$C.keep" "$C"

echo "== 10 first run on this computer: no account, default folder under ~/.local, boots"
if [ -w /dev/kvm ] && command -v qemu-system-x86_64 >/dev/null 2>&1; then
  mv "$C" "$C.keep"; mode img503; : > requests.log
  (unset VOLENT_IMAGES_DIR; echo n | script -qec "$V up" /dev/null > u10.out 2>&1); rc=$?
  { [ $rc -eq 0 ] && grep -aq "asking the public signed release" u10.out && grep -aq "healthy after" u10.out \
    && grep -aq "PREVIEW, dev-signed" u10.out && [ -f "$HOME/.local/share/volent/images/volent/$B.qcow2" ]; } \
    && ok "up with no image and no account: fallback, verified, healthy ($(grep -ao 'healthy after [0-9]*s' u10.out))" || { bad "first-run up (exit $rc)"; tail -15 u10.out; }
  grep -q "auth=yes" requests.log && bad "a sign-in was sent" || ok "no sign-in sent (none exists)"
  (unset VOLENT_IMAGES_DIR; $V status --json) > s10.json
  [ "$(jq -r '.signed_in, .local.state' s10.json | tr '\n' ' ')" = "false up " ] && ok "status --json: signed out, local up $(jq -r .local.where s10.json)" || { bad "json while up"; cat s10.json; }
  $V down > /dev/null 2>&1
  mv "$C.keep" "$C"
else
  echo "SKIP  boot: no usable /dev/kvm or QEMU here"
fi

echo "== 11 nothing installed or registered"
[ ! -s "$T/forbidden.log" ] && ok "no systemctl, package install or browser call" || { bad "forbidden calls"; cat "$T/forbidden.log"; }

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
