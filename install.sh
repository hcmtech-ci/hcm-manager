#!/bin/sh
# HCM Manager public signed-release bootstrap. No embedded application source.
set -eu
VERSION='v1.0.0_hcm'
REPO='hcmtech-ci/hcm-manager'
PIN='3ebc0c418e34b99bb895e7090b01fc019f3031d2761977a9457110f1e1d7415c'
VERIFY_ONLY=no
PACKAGE=
die() { printf '%s\n' "HCM: $*" >&2; exit 1; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --verify-only) VERIFY_ONLY=yes; shift ;;
    --package) [ "$#" -ge 2 ] || die "Missing package path"; PACKAGE=$2; shift 2 ;;
    --help|-h) printf '%s\n' 'Usage: sh install.sh [--verify-only] [--package /path/to/signed-linux.tar.gz]'; exit 0 ;;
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
if [ "$VERIFY_ONLY" = no ]; then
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
if [ -z "$PACKAGE" ]; then command -v curl >/dev/null 2>&1 || missing="$missing curl"; fi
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
printf '\n%s\n' "Starting the verified HCM setup wizard." "Have two DNS names, your Owner details and bot token ready." "Managed Caddy requires Caddy already installed and ports 80/443 free; otherwise prepare an existing HTTPS reverse proxy."
as_root sh install.sh --trusted-key-sha256 "$PIN"
printf '\n%s\n' "Installer completed. Run: hcm" "Verified installer files: $WORK"
