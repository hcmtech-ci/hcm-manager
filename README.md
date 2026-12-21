# HCM Manager

Official signed binary distribution. Application source is maintained separately.

## v1.0.0_hcm — early-access candidate

[Release downloads](https://github.com/hcmtech-ci/hcm-manager/releases/tag/v1.0.0_hcm)

- [Linux guided installation](INSTALL.md)
- [Windows installation](WINDOWS-INSTALL.md)
- [Terminal management (hcm)](CLI.md)
- [Updates](UPDATE.md) and [rollback](ROLLBACK.md)
- [Release notes](RELEASE-NOTES.md)

## Quick installation — Ubuntu / Debian VPS

Use a **fresh test VPS**, not an existing production server. Follow all steps in order before running the command.

| Step | Setup |
| --- | --- |
| 1 | [VPS and SSH login](INSTALL.md#1-vps-and-ssh) |
| 2 | [Install system dependencies](INSTALL.md#2-system-packages) |
| 3 | [Domain and DNS (A/AAAA)](INSTALL.md#3-domain-and-dns) |
| 4 | [Provider firewall + UFW installation and rules](INSTALL.md#4-cloud-firewall-and-ufw) |
| 5 | [Caddy and HTTPS](INSTALL.md#5-https-and-caddy) |
| 6 | [Run HCM installer](INSTALL.md#6-install-hcm) |
| 7 | [Answer every installation prompt](INSTALL.md#7-wizard-answers) |
| 8 | [Check Panel and systemd services](INSTALL.md#8-check-the-panel-and-services) |
| 9 | [Telegram and first-use testing](INSTALL.md#9-telegram-and-first-use-acceptance) |
| 10 | [Troubleshooting and recovery](INSTALL.md#10-troubleshooting-and-recovery) |

**Firewall:** Allow the actual SSH port before enabling UFW; for direct HTTPS allow TCP 80/443 in both the provider firewall and UFW. Never expose internal TCP 8099. See Step 4 for the full safe command sequence. HCM does not automatically configure firewall or DNS; the bootstrap can offer Caddy installation with confirmation.

**မြန်မာလို:** VPS အသစ်ကို SSH ဝင်ပြီး System packages၊ Domain/DNS၊ Cloud Firewall၊ UFW၊ Caddy/HTTPS ပြင်ဆင်မှုများကို [INSTALL.md](INSTALL.md) ထဲက အဆင့် (၁) မှ (၅) အတိုင်း အရင်လုပ်ပါ။ SSH port ကို မဖွင့်ထားဘဲ Firewall မဖွင့်ပါနှင့်။ ပြီးမှ အောက်ပါ Installer Command ကို run ပါ။

### Quick command (Bash)

~~~bash
bash <(curl -fsSL https://raw.githubusercontent.com/hcmtech-ci/hcm-manager/main/install.sh)
~~~

This starts the guided installer on a fresh Ubuntu / Debian VPS. It verifies the signed application package, but directly executes the current `main` bootstrap. Only use it if you trust the publisher and repository; for independent bootstrap verification, use the recommended pinned command below. Prepare DNS and HTTPS before installation.

### One-command installation with pinned bootstrap (recommended)

Copy this single command into a private interactive terminal on a fresh Ubuntu / Debian VPS (root or sudo user). It downloads the pinned public bootstrap, verifies its SHA-256, then verifies the signed release before opening the guided installer. The bootstrap can install missing prerequisites with your confirmation. You need `curl` and `sha256sum` to start.

~~~sh
f=$(mktemp) && curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/hcmtech-ci/hcm-manager/b1c5b207e0d3aa74d11e54d1c7ad66a23ce739bd/install.sh -o "$f" && printf '%s  %s\n' '314e1c54ad3903d629d9e1269fc6bcef81b92003a265d6cf87fbf2d08199b9ca' "$f" | sha256sum -c - && sh "$f"
~~~

Prepare the two DNS hostnames and HTTPS ingress first (see [INSTALL.md](INSTALL.md)). Follow the wizard prompts; after it succeeds run `hcm`. The public bootstrap is pinned to an immutable commit; the stable update worker intentionally ignores this pre-release.

ကိုယ်ပိုင် VPS အသစ်မှာ အပေါ်က command တစ်ကြောင်းကို Copy/Paste လုပ်ပါ။ Install Wizard တက်လာပြီး လိုအပ်တာတွေ ဖြည့်ရန် မေးပါမယ်။

### Manual verification alternative — 1. Install prerequisites

~~~sh
sudo apt-get update
sudo apt-get install -y curl ca-certificates python3 openssl passwd util-linux systemd
~~~

### 2. Download and verify the signed installer

Independently confirm the public-key fingerprint before executing the following block. It detects your CPU architecture, verifies the key, Ed25519 manifest signature and all signed files, and then starts the interactive wizard. Use a normal Linux user with sudo access.

~~~sh
(
set -eu
PUBLIC_REPO='hcmtech-ci/hcm-manager'
PIN='3ebc0c418e34b99bb895e7090b01fc019f3031d2761977a9457110f1e1d7415c'
VERSION='v1.0.0_hcm'
case "$(uname -m)" in
  x86_64) ARCH=amd64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  *) echo 'Unsupported architecture' >&2; exit 1 ;;
esac
WORK=$(mktemp -d)
cd "$WORK"
curl --fail --location --proto '=https' --tlsv1.2 -o release.tar.gz \
  "https://github.com/$PUBLIC_REPO/releases/download/$VERSION/install-linux-$ARCH.tar.gz"
python3 - <<'PYEXTRACT'
import pathlib, tarfile
with tarfile.open("release.tar.gz", "r:gz") as archive:
    members = archive.getmembers()
    names = [m.name for m in members]
    assert len(names) == len(set(names)) and len(names) < 100
    assert all(m.isfile() and pathlib.PurePosixPath(m.name).name == m.name
               and m.name not in (".", "..") and m.size < 500_000_000 for m in members)
    for m in members:
        with open(m.name, "xb") as out:
            out.write(archive.extractfile(m).read())
PYEXTRACT
printf '%s  %s\n' "$PIN" release-public.pem | sha256sum -c -
openssl pkeyutl -verify -pubin -inkey release-public.pem -rawin -in manifest.json -sigfile manifest.sig
python3 - "$ARCH" "$VERSION" <<'PYVERIFY'
import hashlib, json, pathlib, sys
manifest = json.loads(pathlib.Path("manifest.json").read_text())
if (manifest["arch"], manifest["version"]) != tuple(sys.argv[1:]):
    raise SystemExit("Wrong release version or architecture")
for name, expected in manifest["files"].items():
    if pathlib.PurePosixPath(name).name != name or name in (".", ".."):
        raise SystemExit("Invalid manifest filename")
    if hashlib.sha256(pathlib.Path(name).read_bytes()).hexdigest() != expected:
        raise SystemExit("Hash mismatch: " + name)
if not {"install.sh", "setup.py", "hcm", "hcm-release", "SHA256SUMS"} <= manifest["files"].keys():
    raise SystemExit("Missing required signed files")
print("All signed manifest files verified")
PYVERIFY
sha256sum -c SHA256SUMS
chmod u+x hcm hcm-release
sudo sh install.sh --trusted-key-sha256 "$PIN"
)
~~~

### 3. Enter setup information

Enter your own Admin and Mini App domain names, `hcmtech-ci/hcm-manager` as the GitHub repository, Owner username, numeric Telegram ID, password (15+ characters), and bot token. Choose the HTTPS mode and Telegram polling option according to [INSTALL.md](INSTALL.md). Confirm with `INSTALL` only after reviewing the information.

### 4. Open HCM

~~~sh
hcm
hcm version
hcm status
~~~

Open your Admin HTTPS hostname to sign in. For customer access, configure the Mini App in your Telegram bot. Keep credentials and generated encryption keys private.

### Existing installation: diagnose without reinstalling

If the Admin website or Telegram bot does not respond, **do not reinstall or delete the database**. Run this command on the VPS:

~~~sh
f=$(mktemp) && curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/hcmtech-ci/hcm-manager/b1c5b207e0d3aa74d11e54d1c7ad66a23ce739bd/install.sh -o "$f" && printf '%s  %s\n' '314e1c54ad3903d629d9e1269fc6bcef81b92003a265d6cf87fbf2d08199b9ca' "$f" | sha256sum -c - && sh "$f" --diagnose
~~~

The diagnostic checks service states, backend health, DNS, local HTTPS, the public route from the VPS, Telegram polling configuration, and the installer token using read-only Telegram getMe/getWebhookInfo calls when no database credential override is configured. It does not reinstall, reset the firewall, change DNS, remove webhooks, consume Telegram updates, or print secrets. A successful VPS-local test does not prove external access. Send /start to the bot to verify actual delivery.

**မြန်မာလို:** Website/Bot မရလျှင် Install ထပ်မလုပ်ပါနှင့်။ VPS မှာ အပေါ်က diagnostic command ကို run ပြီး FAIL/WARN လိုင်းတွေကို စစ်ပါ။ Token နှင့် password မပို့ပါနှင့်.

## Other platforms

- [Windows installation](WINDOWS-INSTALL.md)
- [Docker Compose management](CLI.md#docker-compose) — private source configuration is available to the Owner; no public Docker image is published yet.
- [Release assets](https://github.com/hcmtech-ci/hcm-manager/releases/tag/v1.0.0_hcm)

Obtain and independently verify the production public-key fingerprint before installing:

`3ebc0c418e34b99bb895e7090b01fc019f3031d2761977a9457110f1e1d7415c`

Use the guide to verify signatures and checksums before execution. This pre-release is intended for isolated owner acceptance. Live Telegram, KBZPay, VPN, public HTTPS, GitHub updates, native arm64/Windows service operation and Docker execution are not fully accepted. The built-in stable updater intentionally ignores pre-releases. No private source or private signing material is distributed here.
