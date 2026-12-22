#!/bin/bash
# Tests for `volent fetch` against a local HTTPS server serving a real signed image.
#   test/preview-fetch.sh WORKDIR DISTDIR
# DISTDIR holds one signed volent-*.manifest, its .sig and its .qcow2 (a make-image
# output). Needs KVM for the boot check. Uses ports 18943 and 47950.
set -u
T=${1:?work dir}; DIST=${2:?dist dir}
mkdir -p "$T/srv" "$T/plugin"; T=$(cd "$T" && pwd) && cd "$T" || exit 2
B=$(basename "$(ls "$DIST"/*.manifest | head -n 1)" .manifest)
cp "$DIST/$B.manifest" "$DIST/$B.manifest.sig" "$T/srv/" && cp --reflink=auto "$DIST/$B.qcow2" "$T/srv/" && echo "$B" > "$T/srv/PREVIEW"
cp -r "$(dirname "$0")/../bin" "$T/plugin/"
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 2 -subj /CN=localhost -addext subjectAltName=DNS:localhost >/dev/null 2>&1
export T
WANT_VERSION=$(sed -n 's/^version=//p' "$T/srv/$B.manifest")
python3 -c '
import http.server, ssl, functools, os
h = functools.partial(http.server.SimpleHTTPRequestHandler, directory=os.environ["T"] + "/srv")
s = http.server.ThreadingHTTPServer(("127.0.0.1", 18943), h)
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(os.environ["T"] + "/cert.pem", os.environ["T"] + "/key.pem")
s.socket = c.wrap_socket(s.socket, server_side=True); s.serve_forever()' > srv.log 2>&1 &
SRV=$!; trap 'kill $SRV; $T/plugin/bin/volent down >/dev/null 2>&1' EXIT; sleep 1
export CURL_CA_BUNDLE=$T/cert.pem VOLENT_PREVIEW_URL=https://localhost:18943 VOLENT_NO_BROWSER=1
export VOLENT_IMAGES_DIR=$T/images XDG_STATE_HOME=$T/state VOLENT_PORT=47950
V=$T/plugin/bin/volent
pass=0; fail=0
ok() { echo "PASS  $1"; pass=$((pass+1)); }
bad() { echo "FAIL  $1"; fail=$((fail+1)); }
reset() { rm -rf $T/images; }
Q=$T/srv/$B.qcow2; M=$T/srv/$B.manifest

echo "== 1 happy path: fetch, then up, then down"
reset
$V fetch --yes > t1.out 2>&1 && [ -f $T/images/preview/$B.qcow2 ] && grep -q "PUBLIC PREVIEW" t1.out && ok "fetch kept a verified preview, labelled" || { bad "fetch"; tail -5 t1.out; }
[ "$(cat $T/images/.preview-version)" = "$WANT_VERSION" ] && ok "version recorded" || bad "version recorded"
ls -a $T/images | grep -q incoming && bad "staging dir left behind" || ok "no staging dir left"
$V up > t1u.out 2>&1 && grep -q "healthy after" t1u.out && grep -q "DEVELOPMENT" t1u.out && ok "up boots the fetched preview to healthy ($(grep -o 'healthy after [0-9]*s' t1u.out))" || { bad "up"; tail -8 t1u.out; }
$V down >/dev/null 2>&1

echo "== 1b the default images folder sits under ~/.local: a dot in a parent folder must not hide the image"
mkdir -p $T/home/.local/share/volent && cp -a $T/images $T/home/.local/share/volent/images
VOLENT_IMAGES_DIR=$T/home/.local/share/volent/images $V up > t1b.out 2>&1 && grep -q "healthy after" t1b.out \
  && ok "up finds the image under a dot folder" || { bad "dot folder"; tail -5 t1b.out; }
$V down >/dev/null 2>&1

echo "== 2 second fetch is a no-op"
$V fetch --yes > t2.out 2>&1 && grep -q "already have" t2.out && ok "already up to date" || { bad "no-op"; tail -3 t2.out; }

echo "== 3 tampered disk is refused and nothing replaces the good preview"
cp -a $Q $Q.good; printf 'X' | dd of=$Q bs=1 seek=4096 conv=notrunc 2>/dev/null
rm -f $T/images/preview/*.manifest.cmp; mv $T/images/preview $T/images/keep
$V fetch --yes > t3.out 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q "DOES NOT MATCH" t3.out && [ ! -e $T/images/preview ] && ok "tampered disk refused (exit $rc), nothing kept" || { bad "tampered disk"; tail -4 t3.out; }
mv $Q.good $Q; rm -rf $T/images/preview; mv $T/images/keep $T/images/preview

echo "== 4 tampered manifest is refused before anything is read from it"
reset; cp -a $M $M.good; sed -i 's/^version=.*/version=9.9.9/' $M
$V fetch --yes > t4.out 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q "SIGNATURE DOES NOT VERIFY" t4.out && ! grep -q "Download\|PUBLIC PREVIEW" t4.out && ok "tampered manifest refused (exit $rc)" || { bad "tampered manifest"; tail -4 t4.out; }
mv $M.good $M

echo "== 5 rollback: an older signed preview than one already seen"
reset; mkdir -p $T/images; echo 1.0.1 > $T/images/.preview-version
$V fetch --yes > t5.out 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q "older than 1.0.1" t5.out && ok "rollback refused (exit $rc)" || { bad "rollback"; tail -4 t5.out; }
VOLENT_ALLOW_OLDER=1 $V fetch --yes > t5b.out 2>&1 && ok "rollback allowed only with VOLENT_ALLOW_OLDER" || { bad "override"; tail -3 t5b.out; }

echo "== 6 hostile pointer"
reset; cp $T/srv/PREVIEW $T/srv/PREVIEW.good; echo '../../etc/passwd' > $T/srv/PREVIEW
$V fetch --yes > t6.out 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q "names no usable image" t6.out && ok "path-like pointer refused (exit $rc)" || { bad "pointer"; tail -3 t6.out; }
mv $T/srv/PREVIEW.good $T/srv/PREVIEW

echo "== 7 plain http is refused"
reset; VOLENT_PREVIEW_URL=http://localhost:18943 $V fetch --yes > t7.out 2>&1; rc=$?
[ $rc -ne 0 ] && [ ! -e $T/images/preview ] && ok "http:// refused (exit $rc)" || { bad "http"; tail -3 t7.out; }

echo "== 8 non-interactive up with no image does not download"
reset; $V up < /dev/null > t8.out 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q "volent fetch" t8.out && [ ! -e $T/images/preview ] && ok "no silent download (exit $rc)" || { bad "non-interactive"; tail -5 t8.out; }

echo "== 9 non-interactive fetch without --yes does not download"
reset; $V fetch < /dev/null > t9.out 2>&1; rc=$?
[ $rc -ne 0 ] && grep -q "fetch --yes" t9.out && [ ! -e $T/images/preview ] && ok "asks for --yes (exit $rc)" || { bad "no --yes"; tail -4 t9.out; }

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
