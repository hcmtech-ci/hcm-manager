# HCM Manager — Linux installation

> Version: `v1.0.0_hcm` (pre-release). Use a fresh test VPS, not an existing production host.

## Step 1 — Prepare a fresh VPS

- Use Ubuntu or Debian with systemd and a normal user with sudo access.
- Suggested starting VPS: 2 vCPU, 4 GB RAM, 100 GB storage (not a universal minimum).
- Prepare two different DNS hostnames, for example `admin.example.com` and `mini.example.com`. Replace these with your own names.
- Point both hostnames to the VPS IP. Permit inbound TCP 80/443 if using dedicated Caddy; never publicly expose port 8099.
- Have your dedicated Telegram bot token, numeric Owner Telegram ID and a new Owner password (at least 15 characters) ready. Keep the secrets private.

Install prerequisites:

~~~sh
sudo apt-get update
sudo apt-get install -y curl ca-certificates python3 openssl passwd util-linux systemd
~~~

For dedicated HTTPS on a fresh VPS, Caddy is optional. Install it only if you choose the managed HTTPS option:

~~~sh
sudo apt-get install -y caddy
sudo ss -ltnp
~~~

Check that ports 80/443 are free; the distro's default Caddy service may already have started. If an existing service is using those ports, do not stop it automatically; use the existing trusted proxy option instead.

## Step 2 — One-command installation

### Quick command (Bash)

~~~bash
bash <(curl -fsSL https://raw.githubusercontent.com/hcmtech-ci/hcm-manager/main/install.sh)
~~~

This starts the guided installer on a fresh Ubuntu / Debian VPS. It verifies the signed application package, but directly executes the current `main` bootstrap. Only use it if you trust the publisher and repository; for independent bootstrap verification, use the recommended pinned command below. Prepare DNS and HTTPS before installation.

### Pinned bootstrap verification (recommended)

On a fresh Ubuntu / Debian VPS with `curl` and `sha256sum`, run the following in a private interactive terminal as root or a user with sudo access. It verifies the pinned bootstrap SHA-256, chooses the architecture, verifies the release key, manifest signature and every signed file, and then opens the setup wizard. Do not bypass a failed verification.

~~~sh
f=$(mktemp) && curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/hcmtech-ci/hcm-manager/0af8d193a07212115a60a5db71a585487507daea/install.sh -o "$f" && printf '%s  %s\n' '36fb2ab5aae827e7b4e2389e2a6f16edba767e672638dd2f35a2e24c2b604dcc' "$f" | sha256sum -c - && sh "$f"
~~~

If it requests prerequisite package installation, review the prompt before accepting. Then proceed to Step 3. This command does not auto-configure DNS, firewall or Caddy.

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

## Step 3 — Complete the guided installation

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

## Step 4 — Open and check HCM Manager

After the wizard reports installation and HTTPS health checks passed:

~~~sh
hcm
hcm version
hcm status
~~~

- Administrator panel: `https://YOUR-ADMIN-HOSTNAME` — sign in using the Owner account created above.
- Customer Mini App: `https://YOUR-MINI-HOSTNAME/mini/` — open through the configured Telegram bot for authenticated customer access.
- Keep both generated encryption keys and the verified initial encrypted backup in a protected offline vault. See the detailed recovery guidance below.
- Run the real VPN, Telegram, payment and reboot acceptance checks on the fresh VPS before using it for customers.

The pre-release is for isolated Owner testing. Stable automatic updates intentionally ignore pre-releases. Docker and native Windows service operation remain unverified; see the platform-specific [CLI](CLI.md) and [Windows installation](WINDOWS-INSTALL.md) guides.

## Additional HTTPS, security and recovery details

For the optional dedicated HTTPS ingress, install the distribution's Caddy
package first. Check whether its default service has already claimed ports 80
or 443. The wizard refuses occupied ports and never stops other services.
Alternatively use an existing trusted HTTPS reverse proxy on the same host.
Do not change a shared proxy or firewall without its operator's approval.

Prepare separate public DNS names for Admin and Mini App. For Caddy, both names
must resolve to this host and inbound TCP 80/443 must be permitted by your
provider. The wizard does not change firewall rules. For an existing local
proxy, configure both names to proxy to 127.0.0.1:8099 with the original Host and
Origin. Restrict the Mini App hostname to /mini, /mini/* and /api/mini/*.
Overwrite forwarded client IP headers at the trusted proxy. Configure valid
public TLS certificates and preserve the Admin origin. Never expose port 8099.

## Verify before execution

Obtain the production public-key fingerprint through an independent trusted
channel. Extract the package into a new directory as an unprivileged user.
Compare release-public.pem with that fingerprint, then verify manifest.json
with OpenSSL and all file hashes against its files object. See the complete installation command above. Stop on any mismatch.
The installer's own checks supplement this initial verification.

~~~sh
sha256sum release-public.pem
openssl pkeyutl -verify -pubin -inkey release-public.pem -rawin -in manifest.json -sigfile manifest.sig
~~~

Verify SHA256SUMS against the signed manifest before using it, as shown above. The checksum list verifies every listed file. For complete signed-manifest
verification the wizard also verifies each file and the host architecture.
Run in a private interactive terminal, using the independently verified pin.

~~~sh
sudo sh install.sh --trusted-key-sha256 FINGERPRINT
~~~

The production fingerprint for this release is
3ebc0c418e34b99bb895e7090b01fc019f3031d2761977a9457110f1e1d7415c.
Confirm it independently before use. The wizard asks for both hostnames,
public GitHub release repository, Owner username, numeric Telegram ID,
password and bot token. Password and token entry are hidden. The Owner
password must have at least 15 characters. Telegram polling is off unless
explicitly enabled; ensure no other consumer or webhook uses the bot.

After confirmation, the wizard creates dedicated accounts and directories,
initializes both databases, creates independent encryption and backup keys,
creates an initial encrypted coordinated backup, installs systemd units and
the signed update worker, and checks loopback and public HTTPS health before
enabling startup. It installs the hcm command. A managed Caddy service is
optional. Verify the Owner login and take both encryption keys from the
protected /etc/hcm-go/service.env into an offline vault using a trusted local
secret-management process. Never paste them into chat or shell history.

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

