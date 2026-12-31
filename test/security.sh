#!/bin/bash
# Tests for the marketplace security-review fixes: curl ignores user config,
# recursive chown stays inside dedicated VOLENT folders, and a declined report
# uses a static GitHub issue title.
#   test/security.sh WORKDIR
# Needs no image, no KVM. Uses port 18946.
set -u
T=${1:?work dir}
rm -rf "$T"; mkdir -p "$T/fakebin" "$T/home" "$T/state" "$T/images"; T=$(cd "$T" && pwd) && cd "$T" || exit 2
HERE=$(cd "$(dirname "$0")" && pwd)
PORT=18946
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 2 -subj /CN=localhost \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1
export T PORT
python3 "$HERE/fake_control.py" > srv.log 2>&1 &
SRV=$!; trap 'kill $SRV 2>/dev/null' EXIT; sleep 1
for b in systemctl omarchy-pkg-add qemu-system-x86_64 xdg-open pkexec; do
  printf '#!/bin/sh\necho "%s $*" >> %s/forbidden.log\nexit 1\n' "$b" "$T" > "$T/fakebin/$b"; chmod +x "$T/fakebin/$b"
done
export PATH="$T/fakebin:$PATH" HOME=$T/home XDG_CONFIG_HOME=$T/home/.config XDG_STATE_HOME=$T/state
export VOLENT_IMAGES_DIR=$T/images CURL_CA_BUNDLE=$T/cert.pem VOLENT_NO_BROWSER=1 VOLENT_NO_LINK=1
export VOLENT_CONTROL_URL=https://localhost:$PORT VOLENT_NO_ACCOUNT=1
unset WAYLAND_DISPLAY DISPLAY
V=$HERE/../bin/volent
C=$XDG_CONFIG_HOME/volent
TOKEN="tok_$(printf 'a1b2c3d4%.0s' 1 2 3 4 5)"
pass=0; fail=0
ok() { echo "PASS  $1"; pass=$((pass+1)); }
bad() { echo "FAIL  $1"; fail=$((fail+1)); }
has() { grep -qF -- "$2" "$1"; }

echo "== 1 authenticated API calls ignore ~/.curlrc"
$V login > l.out 2>&1 </dev/null && [ -s "$C/token" ] && ok "signed in" || { bad "login"; tail -5 l.out; }
printf 'trace-ascii %s/curl.trace\ninsecure\nlocation-trusted\nverbose\n' "$T" > "$HOME/.curlrc"
$V status --json > s1.json && [ "$(jq -r .signed_in s1.json)" = true ] \
  && [ ! -e "$T/curl.trace" ] && ! grep -q "$TOKEN" "$T/curl.trace" 2>/dev/null \
  && ok "curlrc tracing did not run; token never written to a trace file" || { bad "curlrc trace"; cat s1.json; ls -l "$T/curl.trace" 2>/dev/null; }
unset CURL_CA_BUNDLE
$V status --json > s1b.json 2>/dev/null
[ "$(jq -r '.error // empty' s1b.json 2>/dev/null)" = unreachable ] \
  && ok "TLS verification stays on even if curlrc says insecure" || { bad "tls verify"; cat s1b.json; }
export CURL_CA_BUNDLE=$T/cert.pem
rm -f "$HOME/.curlrc" "$T/curl.trace"
grep -q 'vcurl() { curl -q --tlsv1.2' "$V" && ! grep -nE '^[[:space:]]*curl ' "$V" \
  && ok "plugin curl calls use vcurl with -q first" || bad "curl wrapper"

echo "== 2 recursive ownership repair only for dedicated VOLENT folders"
mkdir -p "$T/state/volent" "$T/images" "$T/shared"
chmod 555 "$T/shared"
VOLENT_IMAGES_DIR=$T/shared $V doctor > d2.out 2>&1 || true
has d2.out "not a dedicated VOLENT folder" && ! grep -q "chown -RP .* $T/shared" d2.out \
  && ok "unrelated folder is not offered for recursive chown" || { bad "unrelated chown"; grep -i 'folder\|chown\|writable' d2.out; }
chmod 755 "$T/shared"
VOLENT_IMAGES_DIR=/ $V doctor > d2r.out 2>&1 || true
! grep -qE 'chown -RP [^ ]+ /($| )' d2r.out && ok "/ is never offered for recursive chown" || { bad "/ chown"; grep chown d2r.out; }
VOLENT_IMAGES_DIR=$HOME $V doctor > d2h.out 2>&1 || true
! grep -q "chown -RP .* $HOME" d2h.out && ok "HOME is never offered for recursive chown" || { bad "HOME chown"; grep chown d2h.out; }
chmod 555 "$T/state/volent"
VOLENT_IMAGES_DIR=$T/images $V doctor > d2s.out 2>&1 || true
has d2s.out "chown -RP" && has d2s.out "$T/state/volent" \
  && ok "dedicated state folder can still be offered for repair" || { bad "dedicated chown"; grep -i 'folder\|chown\|writable\|state' d2s.out; }
chmod 755 "$T/state/volent"
# A symlink from the state folder to an unrelated directory must not repair that directory.
mkdir -p "$T/victim"; echo secret > "$T/victim/keep"; chmod 555 "$T/victim"
rm -rf "$T/state/volent"; ln -s "$T/victim" "$T/state/volent"
$V doctor > d2l.out 2>&1 || true
! grep -q "chown -RP .* $T/victim" d2l.out && [ "$(cat "$T/victim/keep")" = secret ] \
  && ok "symlink to an unrelated folder is not offered for recursive chown" || { bad "symlink chown"; grep -i 'chown\|folder\|writable' d2l.out; }
chmod 755 "$T/victim"
rm -f "$T/state/volent"; mkdir -p "$T/state/volent"

echo "== 3 declined or non-terminal report uses a static issue title"
: > "$T/kvm"; chmod 000 "$T/kvm"
VOLENT_KVM_DEV=$T/kvm $V report < /dev/null > r3.out 2>&1
url=$(grep -o 'https://github.com/vinpatel/omarchy-volent/issues/new?[^ ]*' r3.out | head -n 1)
[ -n "$url" ] && grep -q 'title=Help%3A%20VOLENT%20does%20not%20start' <<<"$url" \
  && ! grep -q -- "$T/kvm" <<<"${url%%&*}" && ! grep -q '%E2%9C%97' <<<"$url" \
  && ok "no terminal: static title, diagnostics kept out of the URL" || { bad "report no tty"; cat r3.out; }
(sleep 8; printf 'n\n') | script -qec "VOLENT_KVM_DEV=$T/kvm $V report" /dev/null > r3n.out 2>&1
url=$(grep -ao 'https://github.com/vinpatel/omarchy-volent/issues/new?[^ ]*' r3n.out | head -n 1 | tr -d '\r')
[ -n "$url" ] && grep -q 'title=Help%3A%20VOLENT%20does%20not%20start' <<<"$url" \
  && ! grep -q -- "$T/kvm" <<<"${url%%&*}" \
  && ok "declined: static title, local path kept out of the title" || { bad "report declined"; cat r3n.out; }
(sleep 8; printf 'y\n') | script -qec "VOLENT_KVM_DEV=$T/kvm $V report" /dev/null > r3y.out 2>&1
url=$(grep -ao 'https://github.com/vinpatel/omarchy-volent/issues/new?[^ ]*' r3y.out | head -n 1 | tr -d '\r')
[ -n "$url" ] && grep -q 'title=Help%3A' <<<"$url" && grep -q '%E2%9C%97' <<<"$url" \
  && ok "accepted: diagnostic title and doctor output may go into the issue" || { bad "report yes"; cat r3y.out; }

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
