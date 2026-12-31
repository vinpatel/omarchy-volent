#!/bin/bash
# Tests for `volent doctor` and the automatic fix on a failed `volent up`.
#   test/doctor.sh WORKDIR DISTDIR
# DISTDIR holds one signed volent-*.manifest, its .sig and its .qcow2, served
# from a local HTTPS server as the public signed release. Needs KVM for the boots. Uses
# ports 18944 and 47980-47999. Run it with an absolute script path.
set -u
T=${1:?work dir}; DIST=${2:?dist dir}
mkdir -p "$T/srv" "$T/plugin" "$T/fakebin"; T=$(cd "$T" && pwd) && cd "$T" || exit 2
B=$(basename "$(ls "$DIST"/*.manifest | head -n 1)" .manifest)
cp "$DIST/$B.manifest" "$DIST/$B.manifest.sig" "$T/srv/" && cp --reflink=auto "$DIST/$B.qcow2" "$T/srv/" && echo "$B" > "$T/srv/PREVIEW"
cp -r "$(dirname "$0")/../bin" "$(dirname "$0")/../manifest.json" "$T/plugin/"
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 2 -subj /CN=localhost -addext subjectAltName=DNS:localhost >/dev/null 2>&1
export T
python3 -c '
import http.server, ssl, functools, os
h = functools.partial(http.server.SimpleHTTPRequestHandler, directory=os.environ["T"] + "/srv")
s = http.server.ThreadingHTTPServer(("127.0.0.1", 18944), h)
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(os.environ["T"] + "/cert.pem", os.environ["T"] + "/key.pem")
s.socket = c.wrap_socket(s.socket, server_side=True); s.serve_forever()' > srv.log 2>&1 &
SRV=$!
BG=()
trap 'kill $SRV "${BG[@]}" 2>/dev/null; $T/plugin/bin/volent down >/dev/null 2>&1' EXIT; sleep 1
# VOLENT (Control) does not answer here, so every image comes from the public
# signed release stand-in (the fallback), checked the same way.
export CURL_CA_BUNDLE=$T/cert.pem VOLENT_PREVIEW_URL=https://localhost:18944 VOLENT_NO_BROWSER=1
export VOLENT_CONTROL_URL=https://localhost:1 XDG_CONFIG_HOME=$T/config
export VOLENT_IMAGES_DIR=$T/images XDG_STATE_HOME=$T/state VOLENT_PORT=47980
export VOLENT_NO_LINK=1 VOLENT_NO_ACCOUNT=1
V=$T/plugin/bin/volent
S=$T/state/volent
pass=0; fail=0
ok() { echo "PASS  $1"; pass=$((pass+1)); }
bad() { echo "FAIL  $1"; fail=$((fail+1)); }
has() { grep -qF -- "$2" "$1"; }

# A QEMU that fails the way a real one does; --version still answers.
fake_qemu() { # fake_qemu <message>
  cat > "$T/fakebin/qemu-system-x86_64" <<EOF
#!/bin/sh
[ "\$1" = --version ] && { echo "QEMU emulator version 9.9.9"; exit 0; }
echo "qemu-system-x86_64: $1" >&2
exit 1
EOF
  chmod +x "$T/fakebin/qemu-system-x86_64"
}

echo "== 0 a healthy machine with a verified image: every check passes"
$V fetch --yes > t0f.out 2>&1 || { echo "setup: fetch failed"; tail -5 t0f.out; exit 2; }
$V doctor > t0.out 2>&1; rc=$?
[ $rc -eq 0 ] && has t0.out "all checks pass" && has t0.out "signature and sha256 verify" && ! grep -q '✗' t0.out \
  && ok "doctor: all pass (exit 0)" || { bad "doctor on a good machine (exit $rc)"; cat t0.out; }
$V help > t0h.out 2>&1 && has t0h.out "volent doctor [--fix]" && has t0h.out "volent report" && ! has t0h.out "all checks pass" \
  && $V help --local > t0l.out 2>&1 && has t0l.out "volent doctor [--fix]" \
  && ok "help (and help --local) list doctor and report; help runs no checks" || { bad "help"; cat t0h.out; }

echo "== 1 QEMU fails (another hypervisor holds VT-x): plain reason, needs attention, then a good start clears it"
fake_qemu "failed to initialize kvm: Device or resource busy"
PATH=$T/fakebin:$PATH $V up < /dev/null > t1.out 2>&1; rc=$?
[ $rc -ne 0 ] && has t1.out "checking this machine" && has t1.out "Another virtual machine program" \
  && ok "failed up explains the cause (exit $rc)" || { bad "fake qemu busy"; cat t1.out; }
[ "$(tail -n 1 t1.out | cut -c1-25)" = "volent: did not start: QE" ] && ok "last line says why (what Control shows)" || { bad "last line"; tail -2 t1.out; }
s=$($V status --bar); [ "${s%% *}" = attention ] && ok "status --bar: $s" || bad "status --bar says '$s'"
[ "$($V status --short)" = down ] && ok "status --short unchanged: down" || bad "status --short changed"
[ ! -e $S/node/logkeeper.pid ] && [ ! -e $S/node/disk.qcow2 ] && [ ! -e $S/node/auth-header ] \
  && ok "failed start left no keeper, scratch disk or credential" || { bad "failed start leftovers"; ls -la $S/node; }
$V up > t1u.out 2>&1 && has t1u.out "healthy after" && has t1u.out "You're all set" && [ "$($V status --bar | cut -d' ' -f1)" = up ] && [ ! -e $S/attention ] \
  && ok "real QEMU: healthy, first-run line, attention cleared" || { bad "recovery up"; tail -8 t1u.out; }
$V down >/dev/null 2>&1
$V up > t1v.out 2>&1 && ! has t1v.out "You're all set" && ok "first-run line shown only once" || bad "first-run line repeated"
$V down >/dev/null 2>&1

echo "== 2 the control port is taken at the last moment: another port range, one more start"
fake_qemu "Could not set up host forwarding rule 'tcp:127.0.0.1:47980-:8080'"
PATH=$T/fakebin:$PATH $V up < /dev/null > t2.out 2>&1; rc=$?
[ $rc -ne 0 ] && has t2.out "next start uses another port range" && has t2.out "starting again" \
  && [ "$(grep -c 'QEMU did not start (see' t2.out)" = 2 ] && ok "port fix applied and retried once (exit $rc)" || { bad "port retry"; cat t2.out; }
rm -f $S/attention $S/last-error

echo "== 3 a busy port is reported with the one used instead"
python3 -c 'import socket,time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1",47980)); s.listen(); time.sleep(60)' & BG+=($!); sleep 0.5
$V doctor > t3.out 2>&1
has t3.out "port 47980 is in use by another program; 'volent up' will use 47981" && ok "busy port named" || { bad "busy port"; grep -i port t3.out; }
kill "${BG[-1]}" 2>/dev/null

echo "== 4 missing UEFI firmware: the fix is named; offered once in a terminal, never without one"
cat > $T/fakebin/omarchy-pkg-add <<EOF
#!/bin/sh
echo "\$@" >> $T/pkg-add.log
EOF
chmod +x $T/fakebin/omarchy-pkg-add; rm -f $T/fakebin/qemu-system-x86_64
VOLENT_OVMF_DIRS=$T/none $V doctor > t4.out 2>&1; rc=$?
[ $rc -ne 0 ] && has t4.out "✗ UEFI firmware is not installed" && has t4.out "omarchy-pkg-add edk2-ovmf" \
  && ok "missing firmware named with its fix (exit $rc)" || { bad "missing firmware"; cat t4.out; }
PATH=$T/fakebin:$PATH VOLENT_OVMF_DIRS=$T/none $V doctor --fix < /dev/null > t4n.out 2>&1
[ ! -e $T/pkg-add.log ] && ok "no terminal: nothing installed" || bad "installed without a terminal"
echo y | PATH=$T/fakebin:$PATH VOLENT_OVMF_DIRS=$T/none script -qec "$V doctor --fix" /dev/null > t4t.out 2>&1
[ "$(cat $T/pkg-add.log 2>/dev/null)" = edk2-ovmf ] && has t4t.out "need your password" && [ "$(grep -c 'Do this now' t4t.out)" = 1 ] \
  && ok "terminal: one question, then omarchy-pkg-add edk2-ovmf" || { bad "terminal offer"; cat t4t.out; cat $T/pkg-add.log; }

echo "== 5 /dev/kvm not usable"
: > $T/kvm; chmod 000 $T/kvm
VOLENT_KVM_DEV=$T/kvm $V doctor > t5.out 2>&1; rc=$?
[ $rc -ne 0 ] && has t5.out "$T/kvm is not usable by $(id -un)" && ok "unusable kvm named (exit $rc)" || { bad "kvm"; cat t5.out; }
VOLENT_KVM_DEV=$T/kvm $V up < /dev/null > t5u.out 2>&1; rc=$?
[ $rc -ne 0 ] && has t5u.out "is not usable by" && [ "$($V status --bar | cut -d' ' -f1)" = attention ] \
  && ok "up stops before booting; needs attention (exit $rc)" || { bad "kvm up"; cat t5u.out; }
rm -f $S/attention $S/last-error

echo "== 6 a damaged downloaded image is downloaded again, then the node starts"
Q=$(ls $T/images/volent/*.qcow2); chmod u+w "$Q"; printf 'X' | dd of="$Q" bs=1 seek=8192 conv=notrunc 2>/dev/null
$V doctor > t6.out 2>&1; rc=$?
[ $rc -ne 0 ] && has t6.out "downloaded image is damaged" && ok "damage found (exit $rc)" || { bad "damage check"; cat t6.out; }
$V up < /dev/null > t6u.out 2>&1; rc=$?
[ $rc -eq 0 ] && has t6u.out "downloaded and verified it again" && has t6u.out "healthy after" \
  && ok "up re-downloaded and booted ($(grep -o 'healthy after [0-9]*s' t6u.out))" || { bad "re-download"; tail -15 t6u.out; }
$V down >/dev/null 2>&1

echo "== 7 a half-finished download is removed"
mkdir -p $T/images/.incoming.test1 && head -c 1000000 /dev/zero > $T/images/.incoming.test1/x.qcow2
touch -d '-1 hour' $T/images/.incoming.test1/x.qcow2 $T/images/.incoming.test1
mkdir -p $T/images/.incoming.live && : > $T/images/.incoming.live/y   # in progress: kept
$V doctor --fix > t7.out 2>&1
has t7.out "removed a half-finished download" && [ ! -e $T/images/.incoming.test1 ] && [ -e $T/images/.incoming.live ] \
  && ok "stale download removed, live one kept" || { bad "partial download"; cat t7.out; }
rm -rf $T/images/.incoming.live

echo "== 8 a crashed run's pid file and scratch disk are cleared; nobody else's process is touched"
sleep 300 & SL=$!; BG+=($SL)
mkdir -p $S/node && echo $SL > $S/node/qemu.pid && : > $S/node/disk.qcow2 && : > $S/node/base.qcow2 && echo keep > $S/node/serial.log
$V doctor > t8.out 2>&1; rc=$?
[ $rc -ne 0 ] && has t8.out "crashed run left" && ok "leftovers found (exit $rc)" || { bad "stale pid check"; cat t8.out; }
$V doctor --fix > t8f.out 2>&1; rc=$?
[ $rc -eq 0 ] && has t8f.out "(fixed)" && [ ! -e $S/node/qemu.pid ] && [ ! -e $S/node/disk.qcow2 ] && [ "$(cat $S/node/serial.log)" = keep ] && kill -0 $SL \
  && ok "cleared, console log kept, the unrelated process alive" || { bad "stale pid fix"; cat t8f.out; }

echo "== 9 the start/stop lock held by another program"
bash -c 'exec 9>"$1"; flock 9; exec sleep 60' holder "$S/lock" & BG+=($!); sleep 0.5
$V doctor > t9.out 2>&1
has t9.out "the start/stop lock is held by pid" && ok "lock holder named" || { bad "lock"; cat t9.out; }
$V up < /dev/null > t9u.out 2>&1; rc=$?
[ $rc -ne 0 ] && has t9u.out "another 'volent up' or 'volent down' is running" && [ ! -e $S/attention ] \
  && ok "up refuses, no attention state for a running start (exit $rc)" || { bad "lock up"; cat t9u.out; }
kill "${BG[-1]}" 2>/dev/null; sleep 0.3

echo "== 10 no network"
VOLENT_PREVIEW_URL=https://localhost:1 $V doctor > t10.out 2>&1; rc=$?
[ $rc -eq 0 ] && has t10.out "! cannot reach VOLENT or the public signed release" && ok "image here: a warning only (exit $rc)" || { bad "no net, image"; cat t10.out; }
VOLENT_PREVIEW_URL=https://localhost:1 VOLENT_IMAGES_DIR=$T/empty $V doctor > t10b.out 2>&1; rc=$?
[ $rc -ne 0 ] && has t10b.out "✗ cannot reach the image source to download the image" && has t10b.out "check your internet connection" \
  && ok "no image: a problem with its fix (exit $rc)" || { bad "no net, no image"; cat t10b.out; }

echo "== 11 report: shown first, put in the issue only after a yes, nothing personal, nothing sent"
VOLENT_KVM_DEV=$T/kvm $V report < /dev/null > t11.out 2>&1
url=$(grep -o 'https://github.com/vinpatel/omarchy-volent/issues/new?[^ ]*' t11.out | head -n 1)
[ -n "$url" ] && has t11.out "omarchy-volent#troubleshooting" && has t11.out "nothing is sent" && has t11.out "volent doctor" \
  && [ -s "$T/state/volent/report.md" ] && [ "$(stat -c %a "$T/state/volent/report.md")" = 600 ] \
  && ! grep -q '%E2%9C%93\|%E2%9C%97' <<<"$url" && grep -q 'title=Help%3A%20VOLENT%20does%20not%20start' <<<"$url" \
  && ! grep -q -- "$T/kvm" <<<"${url#*title=}" \
  && ok "no answer: doctor output shown and saved (600), not in the issue URL; static title" || { bad "report, no answer"; cat t11.out; }
(sleep 8; printf 'n\n') | script -qec "VOLENT_KVM_DEV=$T/kvm $V report" /dev/null > t11n.out 2>&1
url=$(grep -ao 'https://github.com/vinpatel/omarchy-volent/issues/new?[^ ]*' t11n.out | head -n 1 | tr -d '\r')
[ -n "$url" ] && grep -q 'title=Help%3A%20VOLENT%20does%20not%20start' <<<"$url" \
  && ! grep -q '%E2%9C%93\|%E2%9C%97' <<<"$url" && ! grep -q -- "$T/kvm" <<<"${url%%&*}" \
  && ok "declined: static title, doctor output kept out of the issue URL" || { bad "report, declined"; cat t11n.out; }
(sleep 8; printf 'y\n') | script -qec "VOLENT_KVM_DEV=$T/kvm $V report" /dev/null > t11y.out 2>&1
url=$(grep -ao 'https://github.com/vinpatel/omarchy-volent/issues/new?[^ ]*' t11y.out | head -n 1 | tr -d '\r')
[ -n "$url" ] && grep -q '%3Cuser%3E' <<<"$url" && ! grep -q -- "$(id -un)" <<<"${url#*title=}" && grep -q '%E2%9C%93\|%E2%9C%97' <<<"$url" \
  && ok "yes: issue URL prefilled (${#url} chars), home and user name taken out" || { bad "report, yes"; cat t11y.out; }

echo "== 12 the account connection keeps its token out of curl's arguments"
! grep -n 'Bearer \$' "$V" | grep -v 'printf\|<<<"\${TOKEN:+header = ' && grep -q -- '-H @"\$4"' "$V" \
  && ok "bearer token only via a header file" || bad "token in argv"
grep -q 'vcurl() { curl -q --tlsv1.2' "$V" && ! grep -nE '^[[:space:]]*curl ' "$V" \
  && ok "every plugin curl call goes through vcurl (-q first, TLS 1.2)" || bad "curl wrapper"

echo "== 13 recursive ownership repair is refused outside dedicated VOLENT folders"
mkdir -p "$T/not-volent" "$T/state/volent"
chmod 555 "$T/not-volent"
VOLENT_IMAGES_DIR=$T/not-volent $V doctor > t13.out 2>&1 || true
has t13.out "not a dedicated VOLENT folder" && ! grep -q "chown -RP .* $T/not-volent" t13.out \
  && ok "unrelated images folder: repair refused" || { bad "unrelated chown"; grep -i 'folder\|chown\|writable' t13.out; }
chmod 755 "$T/not-volent"
chmod 555 "$T/state/volent"
$V doctor > t13b.out 2>&1 || true
has t13b.out "chown -RP" && has t13b.out "$T/state/volent" \
  && ok "dedicated state folder: repair still offered" || { bad "dedicated chown"; grep -i 'folder\|chown\|writable\|state' t13b.out; }
chmod 755 "$T/state/volent"
VOLENT_IMAGES_DIR=$HOME $V doctor > t13c.out 2>&1 || true
! grep -q "chown -RP .* $HOME" t13c.out && ok "HOME is never offered for recursive chown" || { bad "HOME chown"; grep chown t13c.out; }

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
