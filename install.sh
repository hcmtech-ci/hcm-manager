#!/bin/sh
# HCM Manager public signed-release bootstrap. No embedded application source.
set -eu
VERSION='v1.0.0_hcm'
REPO='hcmtech-ci/hcm-manager'
PIN='3ebc0c418e34b99bb895e7090b01fc019f3031d2761977a9457110f1e1d7415c'
VERIFY_ONLY=no
DIAGNOSE=no
PACKAGE=
die() { printf '%s\n' "HCM: $*" >&2; exit 1; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --verify-only) VERIFY_ONLY=yes; shift ;;
    --diagnose) DIAGNOSE=yes; shift ;;
    --package) [ "$#" -ge 2 ] || die "Missing package path"; PACKAGE=$2; shift 2 ;;
    --help|-h) printf '%s\n' 'Usage: sh install.sh [--diagnose | --verify-only] [--package /path/to/signed-linux.tar.gz]'; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done
case "$(uname -m)" in
  x86_64) ARCH=amd64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  *) die "Unsupported CPU architecture" ;;
esac
[ "$(uname -s)" = Linux ] || die "This bootstrap is for Linux only. See WINDOWS-INSTALL.md for Windows."
as_root() {
  if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi
}
diagnose() {
  command -v python3 >/dev/null 2>&1 || die "python3 is required for diagnostics."
  command -v curl >/dev/null 2>&1 || die "curl is required for diagnostics."
  as_root python3 -I - <<'PYDIAG'
import json, os, pathlib, re, sqlite3, stat, subprocess, urllib.error, urllib.request
from urllib.parse import urlsplit
bad = False
def report(name, state, detail=""):
    global bad
    print(f"[{state}] {name}" + (f": {detail}" if detail else ""), flush=True)
    if state in ("FAIL", "WARN"):
        bad = True
def run(args, timeout=12):
    try:
        p = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return 1, ""
def http(name, url, expected, resolve=None):
    args = ["curl", "-q", "--noproxy", "*", "--silent", "--show-error", "--output", "/dev/null",
            "--connect-timeout", "5", "--max-time", "12", "--write-out", "%{http_code}"]
    if resolve:
        args += ["--resolve", resolve]
    code, status = run(args + [url], 15)
    if code == 0 and status in expected:
        report(name, "OK", "HTTP " + status)
    else:
        report(name, "FAIL", "HTTP " + (status if status.isdigit() else "000") + f"; curl exit {code}")
for unit in ("hcm-go.service", "hcm-update.path", "hcm-https.service"):
    rc, state = run(["systemctl", "is-active", unit])
    if unit == "hcm-https.service" and state == "inactive":
        report(unit, "INFO", "inactive; an external proxy may be configured")
    else:
        report(unit, "OK" if rc == 0 and state == "active" else "FAIL",
               state if state in ("active","inactive","failed","activating","deactivating","unknown") else "unavailable")
path = pathlib.Path("/etc/hcm-go/service.env")
try:
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd, "r", encoding="utf-8") as f:
        st = os.fstat(f.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_uid != 0 or st.st_mode & 0o077 or st.st_size > 131072:
            raise ValueError()
        cfg = dict(line.strip().split("=", 1) for line in f if "=" in line and not line.startswith("#"))
except (OSError, ValueError):
    report("Protected HCM configuration", "FAIL", "missing or unsafe permissions; do not publish this file")
    raise SystemExit(1)
def origin(key):
    raw = cfg.get(key, "")
    try:
        u = urlsplit(raw)
        if (u.scheme == "https" and u.hostname and re.fullmatch(r"[a-z0-9.-]+", u.hostname)
                and raw == "https://" + u.hostname):
            return raw, u.hostname
    except ValueError:
        pass
    report(key, "FAIL", "invalid configured hostname")
    return None, None
http("Backend loopback", "http://127.0.0.1:8099/health", {"204"})
for key, label, route, expected in (
    ("ADMIN_WEB_ORIGIN", "Admin", "/health", {"204"}),
    ("MINI_APP_ORIGIN", "Mini App", "/mini/", {"200"}),
):
    base, hostname = origin(key)
    if not base:
        continue
    rc, answers = run(["getent", "ahosts", hostname], 10)
    ips = sorted({line.split()[0] for line in answers.splitlines() if line.split()})
    if rc == 0 and ips:
        report(label+" DNS", "OK", ", ".join(ips))
    else:
        report(label+" DNS", "FAIL", "name could not resolve")
    http(label+" local TLS", base+route, expected, hostname+":443:127.0.0.1")
    http(label+" DNS/public route from VPS", base+route, expected)
    if label == "Admin":
        http("Admin console route", base+"/console/", {"200","302","303","307","308"},
             hostname+":443:127.0.0.1")
print("Public route from the VPS is not independent external-client acceptance.", flush=True)
enabled = cfg.get("GO_ENABLE_TELEGRAM_BOT") == "1"
report("Telegram polling configuration", "OK" if enabled else "WARN", "enabled" if enabled else "disabled")
token = cfg.get("BOT_TOKEN", "")
# The app uses an encrypted database override when configured. Do not read/decrypt it.
try:
    db = pathlib.Path(cfg.get("DB_PATH", ""))
    if db != pathlib.Path("/var/lib/hcm-go/data/shop.sqlite3") or not db.is_file():
        raise ValueError()
    with sqlite3.connect(db.as_uri()+"?mode=ro", uri=True, timeout=3) as conn:
        override = conn.execute("SELECT token_enc IS NOT NULL FROM console_bot_settings WHERE id=1").fetchone()
    if override and override[0]:
        report("Telegram credential", "WARN", "database override exists; use authorized Admin settings to verify active token")
        token = ""
except (sqlite3.Error, OSError, ValueError):
    report("Telegram credential source", "WARN", "could not verify whether database overrides the installer token")
    token = ""
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
def telegram(method):
    try:
        url = "https://api.telegram.org/bot" + token + "/" + method
        req = urllib.request.Request(url, data=b"{}", headers={"Content-Type":"application/json"})
        with opener.open(req, timeout=12) as resp:
            data = json.loads(resp.read(65536))
        if data.get("ok") is True and isinstance(data.get("result"),dict):
            return data["result"]
        report("Telegram "+method, "FAIL", "API response rejected")
    except urllib.error.HTTPError as e:
        report("Telegram "+method, "FAIL", "HTTP "+str(e.code))
    except (OSError, ValueError, TypeError):
        report("Telegram "+method, "FAIL", "DNS, TLS, network or invalid API response")
    return None
if re.fullmatch(r"[0-9]{5,16}:[A-Za-z0-9_-]{20,128}", token):
    me = telegram("getMe")
    if me is not None:
        report("Telegram bot identity", "OK" if me.get("is_bot") is True and isinstance(me.get("id"), int) and me["id"] > 0 else "FAIL")
        webhook = telegram("getWebhookInfo")
        if webhook is not None:
            report("Telegram webhook", "WARN" if webhook.get("url") else "OK",
                   "configured; polling cannot receive updates until owner resolves conflict" if webhook.get("url") else "not configured")
elif token:
    report("Telegram credential", "FAIL", "invalid format")
else:
    report("Telegram API test", "WARN", "active credential not available to this diagnostic")
print("Send /start in the actual bot to verify live polling. No webhook or updates changed.", flush=True)
print("External browser and Telegram delivery still require operator acceptance.", flush=True)
raise SystemExit(1 if bad else 0)
PYDIAG
}
if [ "$DIAGNOSE" = yes ]; then
  [ "$VERIFY_ONLY" = no ] && [ -z "$PACKAGE" ] || die "--diagnose cannot be combined with package options."
  diagnose
  exit $?
fi
if [ "$VERIFY_ONLY" = no ]; then
  [ ! -e /etc/hcm-go ] && [ ! -e /opt/hcm-go ] && [ ! -e /var/lib/hcm-go ] || die "Existing HCM data detected. Do not reinstall. Run this script with --diagnose."
  [ -t 0 ] && [ -t 1 ] || die "Use a private interactive SSH terminal."
  [ -r /etc/os-release ] || die "Cannot identify Linux distribution."
  DIST=$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')
  case "$DIST" in ubuntu|debian) ;; *) die "Use Ubuntu or Debian with systemd, or follow the platform guide." ;; esac
  [ -d /run/systemd/system ] || die "A running systemd host is required."
  if [ "$(id -u)" -ne 0 ]; then command -v sudo >/dev/null || die "Use an account with sudo access."; fi
  printf '\n%s\n' "HCM Manager $VERSION — signed pre-release" "Target: Linux $ARCH" "Use a fresh test VPS, not an existing production installation."
  printf 'Continue with guided installation? [y/N] '
  read -r answer
  case "$answer" in y|Y|yes|YES) ;; *) die "Cancelled; nothing installed." ;; esac
fi
missing=''
for cmd in python3 openssl sha256sum; do
  command -v "$cmd" >/dev/null 2>&1 || missing="$missing $cmd"
done
if [ -z "$PACKAGE" ] || [ "$VERIFY_ONLY" = no ]; then command -v curl >/dev/null 2>&1 || missing="$missing curl"; fi
if [ "$VERIFY_ONLY" = no ]; then
  for cmd in useradd runuser systemd-analyze; do
    command -v "$cmd" >/dev/null 2>&1 || missing="$missing $cmd"
  done
fi
if [ -n "$missing" ]; then
  [ "$VERIFY_ONLY" = no ] || die "Missing verification tools:$missing"
  printf '%s\n' "Missing prerequisites:$missing"
  printf 'Install required Ubuntu/Debian packages using apt? [y/N] '
  read -r answer
  case "$answer" in y|Y|yes|YES) ;; *) die "Install prerequisites manually and retry." ;; esac
  as_root apt-get update
  as_root apt-get install -y curl ca-certificates python3 openssl passwd util-linux systemd coreutils
fi
case "$(openssl version)" in 'OpenSSL 3.'*) ;; *) die "OpenSSL 3 is required." ;; esac
WORK=$(mktemp -d)
chmod 700 "$WORK"
printf '%s\n' "Working directory: $WORK"
if [ -n "$PACKAGE" ]; then
  cp -- "$PACKAGE" "$WORK/release.tar.gz"
else
  curl --fail --show-error --location --proto '=https' --proto-redir '=https' --tlsv1.2 \
    -o "$WORK/release.tar.gz" "https://github.com/$REPO/releases/download/$VERSION/install-linux-$ARCH.tar.gz"
fi
cd "$WORK"
python3 -I - <<'PYEXTRACT'
import pathlib, tarfile
with tarfile.open("release.tar.gz", "r:gz") as archive:
    members = archive.getmembers()
    names = [m.name for m in members]
    if not (0 < len(names) < 100 and len(names) == len(set(names))
            and all(m.isfile() and pathlib.PurePosixPath(m.name).name == m.name
                    and m.name not in ("", ".", "..") and "\\" not in m.name
                    and m.size < 500_000_000 for m in members)
            and sum(m.size for m in members) < 500_000_000):
        raise SystemExit("Unsafe archive layout")
    for m in members:
        with open(m.name, "xb") as out:
            out.write(archive.extractfile(m).read())
PYEXTRACT
printf '%s  %s\n' "$PIN" release-public.pem | sha256sum -c -
openssl pkeyutl -verify -pubin -inkey release-public.pem -rawin -in manifest.json -sigfile manifest.sig
python3 -I - "$ARCH" "$VERSION" <<'PYVERIFY'
import hashlib, json, pathlib, sys
manifest = json.loads(pathlib.Path("manifest.json").read_text())
if (manifest["arch"], manifest["version"]) != tuple(sys.argv[1:]):
    raise SystemExit("Wrong release version or architecture")
files = manifest["files"]
if not {"install.sh", "setup.py", "hcm", "hcm-release", "SHA256SUMS"} <= files.keys():
    raise SystemExit("Missing required signed files")
for name, expected in files.items():
    if pathlib.PurePosixPath(name).name != name or name in ("", ".", "..") or "\\" in name:
        raise SystemExit("Invalid manifest filename")
    if hashlib.sha256(pathlib.Path(name).read_bytes()).hexdigest() != expected:
        raise SystemExit("Hash mismatch: " + name)
actual = {p.name for p in pathlib.Path(".").iterdir()}
if actual != set(files) | {"manifest.json", "manifest.sig", "release.tar.gz"}:
    raise SystemExit("Unexpected archive members")
print("All signed manifest files verified")
PYVERIFY
sha256sum -c SHA256SUMS
[ "$VERIFY_ONLY" = no ] || { printf '%s\n' "Verification passed. No installer executed. Files: $WORK"; exit 0; }
chmod u+x hcm hcm-release
if [ ! -x /usr/bin/caddy ]; then
  printf '%s\n' "Caddy is missing. Managed HTTPS requires the distribution Caddy package."
  printf 'Install Caddy for dedicated HCM HTTPS? [y/N] '
  read -r answer
  case "$answer" in
    y|Y|yes|YES)
      as_root apt-get update
      as_root apt-get install -y caddy
      printf '%s\n' "HCM needs ports 80/443 free. A newly installed stock Caddy may start automatically."
      printf 'Stop and disable ONLY the newly installed unused caddy.service? [y/N] '
      read -r answer
      case "$answer" in y|Y|yes|YES) as_root systemctl disable --now caddy.service ;; *) printf '%s\n' "Review listeners before choosing managed Caddy." ;; esac
      ;;
    *) printf '%s\n' "Use an independently configured HTTPS reverse proxy; choose no in the wizard." ;;
  esac
fi
printf '%s\n' "Before continuing: verify both hostnames resolve to the intended VPS; permit TCP 80/443 in the provider firewall and any host firewall. Do not expose 8099. See INSTALL.md."
printf '\n%s\n' "Starting the verified HCM setup wizard." "Have two DNS names, your Owner details and bot token ready." "Managed Caddy requires Caddy already installed and ports 80/443 free; otherwise prepare an existing HTTPS reverse proxy."
as_root sh install.sh --trusted-key-sha256 "$PIN"
if [ -f /etc/hcm-go/service.env ] && systemctl is-active --quiet hcm-go.service; then
  printf '\n%s\n' "Local installation completed. Running detailed diagnostics (no changes)..." "Verified installer files: $WORK"
  if diagnose; then
    printf '%s\n' "Diagnostics passed; independently test the Admin browser and send /start to the bot. Run: hcm"
  else
    printf '%s\n' "Installation is present but diagnostics reported warnings/failures. Do not reinstall; run --diagnose after resolving them."
    exit 1
  fi
else
  printf '%s\n' "Installation was cancelled or the HCM service did not start. No success is claimed."
  exit 1
fi
