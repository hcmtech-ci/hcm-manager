# HCM Manager — Linux installation (step-by-step)

> Version: `v1.0.0_hcm` (pre-release). Ubuntu / Debian, native systemd, AMD64 / ARM64. Use a fresh test VPS, not a shared production server. Docker and native Windows have separate guides.

## Installation roadmap

1. [VPS and SSH](#1-vps-and-ssh)
2. [System packages](#2-system-packages)
3. [Domain and DNS](#3-domain-and-dns)
4. [Cloud firewall and UFW](#4-cloud-firewall-and-ufw)
5. [HTTPS and Caddy](#5-https-and-caddy)
6. [Install HCM](#6-install-hcm)
7. [Wizard answers](#7-wizard-answers)
8. [Check the panel and services](#8-check-the-panel-and-services)
9. [Telegram and first-use acceptance](#9-telegram-and-first-use-acceptance)
10. [Troubleshooting and recovery](#10-troubleshooting-and-recovery)

## 1. VPS and SSH

**မြန်မာလို:** VPS အသစ်ပြင်ပြီး SSH ဝင်ပါ။ CPU architecture၊ OS နဲ့ systemd ကို စစ်ပါ။

- VPS provider: any suitable VPS with a public IP, working DNS, outbound HTTPS, Ubuntu or Debian with systemd. Suggested starting resources: **2 vCPU / 4 GB RAM / 100 GB storage** (not a universal minimum).
- Prepare two independent DNS hostnames (Admin and Mini App), a dedicated Telegram bot token, your verified numeric Telegram ID, and a new Owner password (15+ characters).
- A root session is supported by the quick installer, but a normal user with sudo access is recommended. The following examples assume a sudo user; as root, omit `sudo` where necessary.
- Have provider console/recovery access ready before changing firewall rules. Keep the existing SSH session open.

From your computer, use the VPS provider's SSH username and IP address. Replace the uppercase placeholders:

~~~sh
ssh VPS_USER@VPS_IP
~~~

If the provider uses a custom SSH port, use `ssh -p ACTUAL_SSH_PORT VPS_USER@VPS_IP`.

Check the VPS in the remote terminal:

~~~sh
cat /etc/os-release
uname -m
free -h
df -h /
ps -p 1 -o comm=
~~~

`x86_64` = AMD64, `aarch64` = ARM64. PID 1 should be systemd. Do not proceed on an unsupported distribution or a VPS already running a production application without a separate review.

## 2. System packages

**မြန်မာလို:** Installer သုံးမယ့် packages တွေကို အရင်ထည့်ပါ။

Install prerequisites with the distribution package manager:

~~~sh
sudo apt-get update
sudo apt-get install -y curl ca-certificates python3 openssl passwd util-linux systemd dnsutils iproute2
~~~

~~~sh
curl --version
python3 --version
openssl version
~~~

The installer requires OpenSSL 3. If the OS requires a security update/reboot, complete it in a planned window on the fresh VPS before proceeding. Do not perform an unattended reboot on an existing shared VPS.

## 3. Domain and DNS

**မြန်မာလို:** Admin နဲ့ Mini App အတွက် Domain နှစ်ခုကို VPS IP ဆီ DNS ချိတ်ပါ။

In your domain provider's DNS settings, add records using your **real** domain and public VPS IP:

| Type | Name (example) | Value |
| --- | --- | --- |
| A | admin | VPS public IPv4 |
| A | mini | VPS public IPv4 |
| AAAA (optional) | admin | VPS public IPv6 |
| AAAA (optional) | mini | VPS public IPv6 |

Example Admin hostname: `admin.example.com`; example Mini App hostname: `mini.example.com`. Replace these examples everywhere. If using a DNS/CDN provider such as Cloudflare, start with DNS-only records for the dedicated Caddy setup. Do not publish AAAA records if IPv6 is not correctly configured and reachable.

Check DNS from the VPS or your computer:

~~~sh
dig +short A admin.example.com
dig +short A mini.example.com
dig +short AAAA admin.example.com
dig +short AAAA mini.example.com
~~~

The records must resolve to the actual server's corresponding public IP. Wait for DNS propagation before continuing.

## 4. Cloud firewall and UFW

**မြန်မာလို:** VPS provider firewall နဲ့ VPS အတွင်း UFW နှစ်ခုလုံးမှာ လိုအပ်တဲ့ port တွေဖွင့်ပါ။ SSH port အမှန်ကို အရင် Allow လုပ်ပြီးမှ UFW enable လုပ်ပါ။

There are normally two layers: the VPS provider's security list / network security group / cloud firewall, and the operating system's firewall (UFW here). Both must allow required traffic. HCM does **not** automatically change either layer.

### 4.1 Provider firewall

In the provider console, review existing rules and add only the necessary inbound TCP rules:

| Port | Purpose | Source |
| --- | --- | --- |
| Actual SSH port (usually 22/TCP) | Server management | Your trusted management IP or network where practical |
| 80/TCP | HTTP and certificate validation | Public (for direct Caddy HTTPS) |
| 443/TCP | HTTPS Admin / Mini App | Public (for direct Caddy HTTPS) |
| 8099/TCP | HCM internal loopback only | **Never allow publicly** |

If public IPv6 is configured, apply equivalent IPv6 rules. If outbound traffic is restricted, make sure DNS and HTTPS to the relevant certificate authorities, GitHub, Telegram and configured 3x-UI management endpoints are permitted. The HCM management VPS does not require VPN client/inbound ports; configure those separately on the VPN server, not here.

Keep provider console access available. Do not remove a working SSH rule or change a shared security list that affects other servers.

### 4.2 Install UFW

Only apply the following default policy to a **fresh dedicated VPS** after reviewing existing firewall rules. If the VPS already uses nftables, another managed firewall or a provider-specific firewall configuration, do not layer UFW blindly; use the existing firewall and equivalent rules instead.

~~~sh
sudo apt-get install -y ufw
sudo ufw status verbose
sudo ss -lntp
~~~

Verify which SSH port the running SSH service uses. The SSH session variable below shows the server-side port as its last field (this may differ from an external NAT port):

~~~sh
printf '%s\n' "$SSH_CONNECTION"
~~~

### 4.3 Allow SSH before enabling the firewall

**Do not close your current SSH session.** If your server actually uses port 22, run:

~~~sh
sudo ufw allow 22/tcp
~~~

For custom SSH ports, replace 22 with the verified port, and allow the corresponding externally mapped port at the provider firewall. If you know your trusted management IP/CIDR, prefer a restricted SSH rule such as `sudo ufw allow from YOUR_TRUSTED_IP_OR_CIDR to any port 22 proto tcp` instead (replace both placeholders/port as needed). Do not add the broad rule as well if restricting access.

### 4.4 Allow HTTPS and set the fresh-host policy

For dedicated Caddy on a public VPS:

~~~sh
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw show added
sudo ufw status numbered
~~~

Do **not** add `ufw allow 8099`, disable all firewall protection, or reset existing firewall rules. If using public IPv6, check that UFW IPv6 support is enabled and assess provider-level IPv6 exposure:

~~~sh
sudo grep '^IPV6=' /etc/default/ufw
~~~

### 4.5 Enable and test

Only after confirming the SSH, HTTP and HTTPS rules and provider-console access:

~~~sh
sudo ufw enable
sudo ufw status verbose
sudo ufw status numbered
~~~

Review the SSH warning before answering yes. Open a **second** SSH connection from your computer to prove access works while keeping the first connection open. If SSH is blocked, use the existing session or the provider recovery console to correct the actual SSH rule; do not flush the firewall or blindly disable it. If you already had UFW active, review the applied changes and verify the second connection.

Reference: [Ubuntu firewall documentation](https://documentation.ubuntu.com/security/security-features/network/firewall/) and [Canonical UFW SSH guidance](https://documentation.ubuntu.com/canonical-kubernetes/main/snap/howto/networking/ufw/).

## 5. HTTPS and Caddy

**မြန်မာလို:** VPS အသစ်ဆို Caddy ထည့်နိုင်ပါတယ်။ အသုံးပြုနေတဲ့ Web Server ရှိရင် မပိတ်ဘဲ Option B ကို ရွေးပါ။

Choose exactly one option. The installation wizard checks public HTTPS and refuses to proceed over occupied ports for a managed Caddy service.

### Option A — Dedicated Caddy (recommended for a new dedicated VPS)

Install the distribution package:

~~~sh
sudo apt-get install -y caddy
caddy version
sudo systemctl status caddy --no-pager
sudo ss -lntp
~~~

Some packages start the distro's own `caddy.service` immediately. The HCM wizard creates a **different** unit, `hcm-https.service`, and requires free ports 80/443. Only on a fresh host, if you have confirmed the stock Caddy service has just been installed and serves no other site, stop and disable that unused stock unit:

~~~sh
sudo systemctl disable --now caddy.service
sudo ss -lntp
~~~

Do not stop Nginx, Apache, Caddy or any other service that serves an existing website. If ports 80/443 are still occupied by other services, use Option B or a separate VPS. Also ensure loopback port 8099 is not occupied. The HCM-managed Caddy service provisions certificates for your two DNS hostnames and is enabled only after the health checks pass.

Reference: [Caddy HTTPS quick-start](https://caddyserver.com/docs/quick-starts/https), [Automatic HTTPS](https://caddyserver.com/docs/automatic-https).

### Option B — Existing trusted HTTPS reverse proxy

Use this only if you administer an existing proxy on the same VPS. Before running HCM, configure real certificates for both hostnames and proxy both to `127.0.0.1:8099`, preserving original Host and Origin, with trusted forwarded IP headers overwritten at the proxy boundary. For the Mini App host, allow only `/mini`, `/mini/*`, and `/api/mini/*`; return 404 for all other routes. Never expose 8099 externally. Use the proxy's own approved configuration and test TLS; the upstream backend will become available when HCM starts. Choose `no` at the managed Caddy prompt.

## 6. Install HCM

**မြန်မာလို:** Domain၊ Firewall နဲ့ HTTPS အဆင်သင့်ဖြစ်ပြီဆို Quick Command ကို run ပါ။

### Quick command (Bash)

~~~bash
bash <(curl -fsSL https://raw.githubusercontent.com/hcmtech-ci/hcm-manager/main/install.sh)
~~~

This starts the guided installer on a fresh Ubuntu / Debian VPS. It verifies the signed application package, but directly executes the current `main` bootstrap. Only use it if you trust the publisher and repository; for independent bootstrap verification, use the recommended pinned command below. Prepare DNS and HTTPS before installation.

### Pinned bootstrap verification (recommended)

On a fresh Ubuntu / Debian VPS with `curl` and `sha256sum`, run the following in a private interactive terminal as root or a user with sudo access. It verifies the pinned bootstrap SHA-256, chooses the architecture, verifies the release key, manifest signature and every signed file, and then opens the setup wizard. Do not bypass a failed verification.

~~~sh
f=$(mktemp) && curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/hcmtech-ci/hcm-manager/b1c5b207e0d3aa74d11e54d1c7ad66a23ce739bd/install.sh -o "$f" && printf '%s  %s\n' '314e1c54ad3903d629d9e1269fc6bcef81b92003a265d6cf87fbf2d08199b9ca' "$f" | sha256sum -c - && sh "$f"
~~~

If it requests prerequisite package installation, review the prompt before accepting. Then proceed to Step 7. This command does not auto-configure DNS or firewall. If Caddy is missing, the bootstrap offers to install the distribution package; stopping a newly installed unused stock Caddy service requires separate confirmation.

### Manual download and verification alternative

This command selects Linux AMD64 or ARM64 automatically and uses the published `v1.0.0_hcm` **pre-release**. Independently confirm the public-key fingerprint before copying the command. Run as a normal user in a private interactive SSH terminal, not from a shared terminal or CI.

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

If any download, signature or checksum verification fails, stop. Do not bypass it.

## 7. Wizard answers

**မြန်မာလို:** Installer မေးတဲ့အချက်တွေကို အောက်ကဇယားအတိုင်း ကိုယ့်အချက်အလက်နဲ့ ဖြည့်ပါ။

The public bootstrap first asks whether to continue; answer `yes` only on the fresh test VPS. If it asks permission to install missing system packages, review the prompt. Then the signed wizard asks the following in order:

| Installer prompt | What to enter |
| --- | --- |
| Use a dedicated Caddy HTTPS service on free ports 80/443 | `yes` if Caddy is installed, ports are free, and both DNS names are ready; otherwise `no` only if a trusted HTTPS proxy has been configured. |
| Admin hostname | Your real Admin DNS name, e.g. `admin.example.com` (no https://). |
| Separate Mini App hostname | Your different Mini App DNS name, e.g. `mini.example.com`. |
| Public GitHub release repository (owner/repo) | `hcmtech-ci/hcm-manager` |
| Owner username | Your chosen username. |
| Verified Owner Telegram numeric ID | Your own numeric Telegram ID, not @username. |
| Owner password / Confirm Owner password | Your chosen password, at least 15 characters; re-enter it. |
| Dedicated Telegram bot token | Your own bot token, entered privately. |
| Enable Telegram polling now | `yes` only if no other bot process or webhook consumes the same token; otherwise `no`. |
| Type INSTALL to confirm | Review all configuration and type `INSTALL` only when correct. |

Password and token input is hidden. Do not paste them into GitHub, chat, shell commands, or logs.

## 8. Check the panel and services

**မြန်မာလို:** Install ပြီးရင် hcm command၊ Service status နဲ့ HTTPS ကိုစစ်ပြီး Panel ဝင်ပါ။

After the signed wizard finishes, the public bootstrap runs diagnostics. Warnings/failures must be resolved before acceptance; do not reinstall. Open a fresh terminal if necessary.

~~~sh
hcm
hcm version
hcm status
sudo systemctl is-active hcm-go.service
sudo systemctl is-enabled hcm-go.service hcm-update.path
sudo ss -lntp
~~~

If using HCM-managed Caddy only:

~~~sh
sudo systemctl is-active hcm-https.service
sudo systemctl is-enabled hcm-https.service
~~~

Replace the example DNS hostnames before running:

~~~sh
curl -fsS http://127.0.0.1:8099/health
curl -fsS https://admin.example.com/health
curl -fsS -o /dev/null -w 'Mini App HTTP %{http_code}\n' https://mini.example.com/mini/
~~~

Check public HTTPS separately from your computer as well, with certificate validation enabled. Do not use `curl -k` to hide a TLS error. Check the Mini App hostname serves only its intended paths (Admin routes must not be available there).

- Open `https://admin.example.com` in your browser and log in with the Owner account from Step 7.
- Confirm `hcm version` reports `v1.0.0_hcm`.
- Keep both generated encryption keys from the protected `/etc/hcm-go/service.env`, and the initial encrypted coordinated backup, in an offline vault. Do not print or paste the environment file. Follow [ROLLBACK.md](ROLLBACK.md) for recovery.
- `hcm help` lists supported commands. See [CLI.md](CLI.md) for management.

## 9. Telegram and first-use acceptance

**မြန်မာလို:** Telegram Bot၊ 3x-UI ချိတ်ဆက်ခြင်း၊ Key၊ Wallet၊ Backup နဲ့ reboot စမ်းသပ်မှုတွေကို အစဉ်လိုက်လုပ်ပါ။

Use a dedicated test Telegram bot. Create/manage it using the official [@BotFather](https://t.me/BotFather); keep the token private. Make sure no other poller or webhook uses the same token before enabling HCM polling. If polling was left off, use the protected Telegram settings workflow in [CLI.md](CLI.md) and the Admin panel. Verify the `/start` response using the customer's test account. Configure the bot's Mini App URL as `https://mini.example.com/mini/` and verify in Telegram, not merely in an unauthenticated browser.

In the Admin panel, use isolated test settings:

1. Add a 3x-UI panel through its protected management connection (Management URL and Customer VPN host are separate). Test the connection before saving or issuing keys.
2. Create the intended server groups and plans; check capacity and allocation.
3. Test a synthetic issuance, Key/SUB copying, redemption, renewal and expiration behavior with an authorized test account.
4. Configure a test KBZPay account and validate the proof-of-payment / wallet workflow using approved test transactions; avoid crediting production wallets.
5. Verify encrypted backup and a restore in a separate disposable environment; save encryption/recovery keys offline.
6. During a planned fresh-VPS maintenance window, reboot and verify the service restarts, HTTPS works, Telegram responds and databases persist.
7. Check update availability and rollback guidance using [UPDATE.md](UPDATE.md) and [ROLLBACK.md](ROLLBACK.md). The stable updater intentionally ignores this pre-release.

Live Telegram, payment, VPN, public HTTPS, fresh-VPS reboot, and GitHub update/rollback are acceptance checks. The current release candidate is not fully production-accepted.

## 10. Troubleshooting and recovery

**မြန်မာလို:** Error တွေ့ရင် အောက်ကဇယားအတိုင်း အရင်စစ်ပါ။ ရှိပြီးသား database ကို မဖျက်ပါနှင့်။

| Symptom | Check |
| --- | --- |
| SSH unreachable | Provider console, actual SSH port, provider firewall and UFW; use recovery console rather than changing unrelated rules. |
| DNS wrong | A/AAAA values and propagation; do not use an incorrect IPv6 record. |
| Port occupied | `sudo ss -lntp`; identify the owner. Do not kill an unknown service. |
| TLS certificate error | Both DNS names, ports 80/443, provider firewall and Caddy log; do not bypass certificate verification. |
| Download/signature error | Check the network and official release URL; stop on mismatch. |
| Cloudflare 522 / external HTTPS times out while local TLS works | Check the actual origin IP assignment, provider ingress, OS firewall/routing, and independent external connectivity. Do not switch to insecure HTTP or disable TLS validation. |
| Bot does not respond | Check whether polling is enabled, token is correct and no other bot consumer is active. Do not publish token or raw logs. |
| Existing/partial installation | Preserve all data and configuration; do not rerun the fresh-install wizard over it. |

### Existing installation: diagnose without reinstalling

If the Admin website or Telegram bot does not respond, **do not reinstall or delete the database**. Run this command on the VPS:

~~~sh
f=$(mktemp) && curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/hcmtech-ci/hcm-manager/b1c5b207e0d3aa74d11e54d1c7ad66a23ce739bd/install.sh -o "$f" && printf '%s  %s\n' '314e1c54ad3903d629d9e1269fc6bcef81b92003a265d6cf87fbf2d08199b9ca' "$f" | sha256sum -c - && sh "$f" --diagnose
~~~

The diagnostic checks service states, backend health, DNS, local HTTPS, the public route from the VPS, Telegram polling configuration, and the installer token using read-only Telegram getMe/getWebhookInfo calls when no database credential override is configured. It does not reinstall, reset the firewall, change DNS, remove webhooks, consume Telegram updates, or print secrets. A successful VPS-local test does not prove external access. Send /start to the bot to verify actual delivery.

**မြန်မာလို:** Website/Bot မရလျှင် Install ထပ်မလုပ်ပါနှင့်။ VPS မှာ အပေါ်က diagnostic command ကို run ပြီး FAIL/WARN လိုင်းတွေကို စစ်ပါ။ Token နှင့် password မပို့ပါနှင့်.

After an installed service exists, use:

~~~sh
hcm status
hcm logs
sudo systemctl status hcm-go.service --no-pager
~~~

For HCM-managed HTTPS only:

~~~sh
sudo systemctl status hcm-https.service --no-pager
sudo journalctl -u hcm-https.service -n 50 --no-pager
~~~

Review logs privately; redact token, password, customer data, VPN credentials and private configuration before sharing diagnostics.

## Existing or interrupted installation

The wizard refuses existing paths, accounts and units. It never replaces a
database. On failure it stops services it started and retains all files,
including partial databases and encrypted backups. Inspect the exact paths and
systemd state as root. Do not rerun over the partial installation or delete
markers. Preserve /etc/hcm-go, /var/lib/hcm-go, /var/lib/hcm-update-backups,
the signed installer and any Caddy state. Use the coordinated restore and
rollback instructions in ROLLBACK.md. For an unrecognized partial install,
recover on a fresh host after preserving evidence.

Use hcm help or hcm for management. See CLI.md. Updates and rollback use the
Owner-authenticated signed worker. Keep both encryption keys and verified
backups offline. The installer does not configure a public firewall, change
3x-UI or create VPN clients.

