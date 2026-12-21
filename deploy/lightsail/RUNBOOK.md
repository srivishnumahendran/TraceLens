# TraceLens on Amazon Lightsail: runbook

**Status (2026-12-21): release `97334810d4ec` is served at <https://16.178.65.23/tracelens/>** (image `sha256:a3a6f68d…4ac8`, deployed 2026-12-10 03:34 UTC; moved from `/` to `/tracelens/` on 2026-12-21 03:46 UTC with the same image). Rollback image `tracelens:28a5744b7923` (`sha256:4eb2b214…5fde`, first verified 2026-12-07) is still loaded on the instance. Closeout summary: [docs/COMPLETION_RECORD.md](../../docs/COMPLETION_RECORD.md). Resource IDs, provenance and costs are also in [docs/BUILD_STATUS.md](../../docs/BUILD_STATUS.md); test results in [docs/EVIDENCE.md](../../docs/EVIDENCE.md).

## Architecture

```
Browser ──HTTPS 443 / HTTP 80──▶ Lightsail static IPv4 ──▶ instance tracelens-1 (Ubuntu 24.04, Docker Compose)
                                                         ├─ caddy:2.11.9-alpine   Let's Encrypt IP certificate (shortlived),
                                                         │                         25 MB body cap, timeouts, security headers
                                                         └─ tracelens:<git-sha>    React + FastAPI + 2 CPU checkpoints
                                                                                   (port 8502: Compose network only)
```

The frontend and backend are in one image. The instance never builds: `ship-image.sh` sends the exact image that passed `scripts/verify_docker.sh`, and checks that the image ID is identical on both ends. There is no registry (ECR is not needed, because the Mac build and Lightsail are both x86_64).

| Item | Value |
|---|---|
| Region / AZ | ap-southeast-2 (Sydney) / ap-southeast-2a |
| Instance | `tracelens-1` (`i-0dc63fb2cc7543084`), Linux/Unix, Ubuntu 24.04 LTS, bundle `small_3_2` (US$12, 2 GB, 2 vCPU, 60 GB, 1,536 GB transfer, public IPv4) |
| Static IP | `tracelens-ip` = `16.178.65.23` |
| SSH key | `tracelens-admin` (RSA-4096, generated locally at `~/.ssh/tracelens-lightsail`; only the public key is uploaded; fingerprint `fa:11:c3:b7:09:05:20:d4:af:90:39:5f:0b:9a:07:c3`) |
| Firewall | TCP 80 and 443 open to everyone (IPv4 and IPv6); TCP 22 only from the admin's current IP/32 (updated 2026-12-08 from `<previous-admin-ip>/32` to `<admin-ip>/32` after the home IP changed) plus Lightsail browser SSH (`lightsail-connect`); nothing else |
| Public URL | `https://16.178.65.23/tracelens/` |

## Public paths

| Path | Served by | Notes |
|---|---|---|
| `/tracelens/` | TraceLens | Caddy strips `/tracelens`; `UVICORN_ROOT_PATH` in `compose.yaml` keeps generated redirects and OpenAPI URLs correct. `/tracelens` → 308 |
| `/careeros/` | CareerOS | Prefix kept (its image is built with `BASE_PATH=/careeros`). `/careeros` → 308 |
| `/` | Caddy | **Temporary** 302 to `/tracelens/`, until a portfolio site is hosted there |
| `/api/*` | TraceLens | **Temporary**: the URLs used before 2026-12-21. See "Remove the temporary root API" |
| anything else | Caddy | 404. `/guardianswarm/` is reserved for a future app |

- **Add an app:** put it on the `tracelens_default` network without publishing a port, and add `redir /<app> /<app>/ 308` plus a `handle` (prefix kept) or `handle_path` (prefix stripped) block with its own headers.
- **Host a site at `/`:** in the `Caddyfile`, replace `redir / /tracelens/ 302` and the final 404 `handle` block with that site's `handle` block. TraceLens does not need to move again. Also change the `expect 302 /` check in `apply-config.sh` and the root and 404 checks in `tests/e2e/verify_routing.py`.
- **Remove the temporary root API:** do this only after the updated `uptime.yml` is on `main` and has passed. Confirm nothing else uses it (`docker compose logs caddy --since 48h | grep '"uri":"/api/'`; scanners do not count). Then delete the `handle /api/*` block, use `/tracelens/api/ready` in `apply-config.sh`'s checks, and drop `/api/ready` from `verify_routing.py`. After that, a rollback to a layout from before 2026-12-21 needs those checks changed back.

Test any change with `bash scripts/verify_routing.sh <image-tag>`, then apply it as in "Change the configuration".

## HTTPS on a bare IP address (no domain)

- **Let's Encrypt** issues IP-address certificates only under the **`shortlived` profile**, which gives about 6 days of validity. This has been generally available since 2026-01-15. The production ACME directory advertises `shortlived` (checked 2026-12-07).
- **Caddy's default** for an IP site is its *internal, untrusted* CA. That's why the Caddyfile sets `tls { issuer acme { dir {$TRACELENS_ACME_CA}; profile shortlived } }` explicitly. `caddy adapt` confirms the IP's only issuer is Let's Encrypt production with `profile: shortlived`.
- **`default_sni` is required.** Browsers send no SNI for IP URLs, and behind Lightsail NAT plus Docker port forwarding, Caddy only sees its container address. A local reproduction showed that without `default_sni` every handshake fails (`tlsv1 alert internal error`), and with it they succeed.
- **Renewal** is configured to be automatic and is handled by Caddy (ACME Renewal Information, ARI, plus Caddy's own lifetime checks). Renewed certificates are hot-swapped without a restart. No cron job or Certbot is needed. **Tested only against Pebble** (Let's Encrypt's test server): Caddy 2.11.9 renewed 240 s certificates every ~2.3 min, the served serial changed, and strict verification passed throughout. **Production renewal has not been observed yet**; see "Certificate renewal: production follow-up".
- **Persistence:** certificates and the ACME account live in the `caddy_data` volume. A restart reloads them instead of re-issuing. **Never run `docker compose down -v`** on the server: it deletes certificates and risks Let's Encrypt rate limits.
- **Watchdog:** `healthwatch.sh` (cron, every 5 min) logs the hours left on the certificate and warns below 48 h. A certificate or TLS problem **never** restarts the app (see "Watchdog" below). Since 2026-12-09 its warnings reach a person by email through the heartbeat in "Alerting" (failure email confirmed by the owner). Production renewal still needs the manual check below until it has been observed.
- **Not used:** self-signed or staging certificates, or browser-warning bypasses. To rehearse issuance against Let's Encrypt **staging** first, set `TRACELENS_ACME_CA=https://acme-staging-v02.api.letsencrypt.org/directory` in `.env`. A staging certificate is **not** a successful deployment, so switch back to production and verify trust afterwards.

### Certificate renewal: production follow-up

**Original certificate (checked 2026-12-07 06:50 UTC from the admin Mac, normal validation; historical):** issuer Let's Encrypt `YE1`, SAN `IP Address:16.178.65.23`, serial `06601630686A70D9FBF5128A3911EC92A5EF`, valid 2026-12-07 05:21:52 UTC → **2026-12-13 21:21:51 UTC (14 December 08:21 AEDT)**.

**Renewal evidence before the first renewal (historical, 2026-12-07 to 2026-12-10):** Caddy had fetched Let's Encrypt's ARI renewal window and stored it with the certificate (`/data/caddy/certificates/acme-v02.api.letsencrypt.org-directory/16.178.65.23/16.178.65.23.json`). Suggested window 2026-12-10 12:15–15:26 UTC; Caddy's selected renewal time **2026-12-10 14:03 UTC (11 December 01:03 AEDT)**. This shows renewal is *scheduled*. It does not show that renewal succeeded.

| | Status |
|---|---|
| Renewal against the test server (Pebble, local) | ✅ observed repeatedly |
| Renewal against Let's Encrypt production | ✅ **observed twice, automatic** (checked 2026-12-16): 2026-12-10 13:56:49 UTC (serial `05988765…`) and 2026-12-13 22:36:46 UTC (serial `05BD4589…`, valid until 2026-12-20 13:38:13 UTC). No errors, no restart. Details: docs/EVIDENCE.md "Final closeout checks" |

**Renewal check** (first done 2026-12-16; now needed only after an alert). From the project root on the Mac:

```bash
curl -vsS -o /dev/null https://16.178.65.23/tracelens/api/ready 2>&1 | grep -E 'expire date|subjectAltName|issuer|HTTP/'
ssh -i ~/.ssh/tracelens-lightsail ubuntu@16.178.65.23 'journalctl -t tracelens-healthwatch -n 1 -o cat; cd /opt/tracelens && docker compose logs caddy --since 120h --no-log-prefix | grep -v http.log.access | grep -iE "renew|obtain|error|fail" | tail -8'
```

The first command needs no AWS or SSH access and is enough to tell whether the certificate renewed. The second needs SSH, which only allows the admin IP recorded at provisioning. If your home IP has changed (as it had on 2026-12-08), use the Lightsail console's browser SSH, or sign in (`aws login --profile tracelens-operator`) and re-run `AWS_PROFILE=tracelens-operator bash deploy/lightsail/provision.sh --apply`, which reuses the existing resources (creating nothing new when they all exist) and re-applies the firewall rules with your current IP; run it without `--apply` first to see the plan.

**Renewed** = `expire date` is later than `Dec 13 21:21:51 2026 GMT`, `subjectAltName` still matches `16.178.65.23`, and the Caddy log shows `certificate renewed successfully`. Record the new serial and dates in docs/EVIDENCE.md. Until then, describe renewal as tested on Pebble only.

**If fewer than 48 hours remain (after 2026-12-11 21:21 UTC = 12 December 08:21 AEDT) and the certificate has not renewed:**

1. Diagnose; don't restart yet: `docker compose logs caddy --since 48h | grep -v http.log.access | grep -iE "acme|renew|error"`. Check that TCP 80 and 443 are open in the Lightsail firewall (`aws lightsail get-instance-port-states --instance-name tracelens-1`), that `tracelens-ip` is still attached to `tracelens-1`, and that the host reaches Let's Encrypt: `curl -sS -o /dev/null -w '%{http_code}\n' https://acme-v02.api.letsencrypt.org/directory`.
2. Fix the cause you found (firewall, static IP, `.env` `TRACELENS_SITE_ADDRESS`, disk space).
3. Then trigger **one** retry: `touch .maintenance && docker compose restart caddy; rm -f .maintenance`. Caddy reuses its stored account and retries with its own back-off. Check again after 15 minutes.
4. **Do not** force issuance repeatedly, loop restarts, delete `caddy_data`, or run `docker compose down -v`. Let's Encrypt rate-limits failed validations and repeated issuance, and lockout would extend the outage.
5. If it is still not renewed with less than 24 h left, update the README's "Live demo" line to say the demo is temporarily unavailable. Never tell users to click through a certificate warning, and do not switch to a staging or self-signed certificate.

### Certificate renewal procedure (general)

| Situation | Action |
|---|---|
| Normal | Nothing to do. Check with `journalctl -t tracelens-healthwatch -n 5` (`cert_hours_left`) and `docker compose logs caddy \| grep -i certif` |
| `cert_hours_left` < 48 without renewal | Follow the 5 steps above |
| Certificate expired | Same steps. While it's expired, browsers will show an error: do not tell users to bypass it |
| Static IP changed (new IP) | Update `TRACELENS_SITE_ADDRESS` in `.env`, then run `docker compose up -d`. Caddy obtains a certificate for the new IP |

## Measured requirements

| Metric | Local Docker (Intel Mac, 12 CPUs) | Lightsail `small_3_2` (2026-12-07) |
|---|---|---|
| Image | 1.70 GiB unpacked; 421 MB gzip release archive (was 2.41 GiB / 589 MB before v1.1) | same image ID; transfer + load took ~2 min 20 s |
| Container memory, idle after warm-up | 341 MiB | 381–428 MiB |
| Memory during API checks | highest 2 s sample 451 MiB | cgroup peak 562 MiB; host 1,023 MiB available, swap 0 |
| 4 concurrent ~19 MP uploads (cap 2) | — | 2 × 429, 2 × 200 (6.9 s, 9.1 s); app 643 MiB, cgroup peak 969 MiB; host 820 MiB available; swap 0 |
| Warm analysis latency (client side, 5 requests) | median 1.34 s / 1.09 s | median 2.34 s / 1.98 s (range 1.77–2.94 s; includes ~1.3 MB upload + 3.7 MB response over the internet) |
| Restart to ready | liveness ~5 s, ready <1.5 s later | public `/api/ready` 200 again 9 s after `docker compose restart`; same certificate served |
| Instance CPU during the tests (Lightsail metric, 5-min buckets) | — | average 13.9 % / 12.8 %, maximum 41.8 % / 37.9 % |
| Burst capacity during the tests | — | **0 %** at first (new instance), 0.19 % / 33 s afterwards |

The Lightsail latencies were measured with almost no burst credit, so they are close to baseline-CPU behaviour for this bundle. They describe single requests, not sustained capacity. No throughput figure is claimed: one worker processes one analysis at a time, with at most 2 in flight.

**Plan choice:** $12 (2 GB). The measured worst case (1.15 GiB) doesn't fit the $7 plan (1 GB) alongside the OS and Docker. The app container is limited to 1536 MiB, and `setup-instance.sh` adds 2 GiB of swap. The upgrade path is the $24 plan (4 GB), via snapshot.

## Cost estimate (budget: A$50/month total)

| Item | USD/month | Notes |
|---|---|---|
| Lightsail Linux $12 bundle (2 GB, 2 vCPU, 60 GB SSD, public IPv4, **1.5 TB transfer in Sydney**: Sydney bundles include half the listed 3 TB) | 12.00 | AWS pricing page, 2026-12-07; billed hourly up to the monthly price |
| Static IP (attached) | 0.00 | "Included in all Lightsail plans". Release it at teardown |
| Data transfer within 1.5 TB | 0.00 | Not expected to be exceeded by a demo |
| Let's Encrypt certificate | 0.00 | |
| Snapshots | 0.00 | None planned ($0.05/GB-month if created) |
| **Subtotal** | **12.00** | |
| GST 10% (AWS Australia charges GST to Australian accounts) | 1.20 | AWS tax help page |
| **Total incl. GST** | **13.20** | |
| **In AUD at 1.52 AUD/USD** (frankfurter.dev 1.5225 on 2026-12-04; open.er-api 1.5190 on 2026-12-07) | **≈ A$20.10** | |
| Card foreign-transaction fee, if your card charges one for USD (bank-dependent, commonly up to ~3%) | ≈ A$0.60 | Avoidable if AWS bills you in AUD; check Billing → Payment preferences |
| **Expected total** | **≈ A$20–21/month** | **A$29–30 below the A$50 limit.** A partial month costs proportionally less |

Not counted: any free-tier credit; domain (none); paid monitoring (none). A one-week demo costs about A$5. Exchange-rate movement of ±10% changes the total by about ±A$2.

## 0. Prerequisites and AWS access

1. **AWS CLI v2** (≥ 2.32 for `aws login`) is installed user-locally at `~/aws-cli/aws`. Official installer: `curl -fsSL https://awscli.amazonaws.com/AWSCLIV2.pkg -o /tmp/AWSCLIV2.pkg && sudo installer -pkg /tmp/AWSCLIV2.pkg -target /`.
2. **Sign in with temporary credentials only** (`aws login`; no access keys anywhere).

### Operator identity: moving off the root user

The first deployment (2026-12-07) used the **root user** through `aws login` (temporary credentials; the account has no access keys). On inspection the account had no IAM users, only AWS service-linked roles (2), no IAM Identity Center instance and no AWS Organization, and **root MFA was not enabled**. Identity Center would need an Organization; for one person and one Lightsail stack, an IAM user signing in with `aws login` (console credentials, no access keys) is the smallest change.

Created on 2026-12-07 (IAM is free):

| Item | Value |
|---|---|
| IAM user | `tracelens-operator` (tag `project=tracelens`). **No console password, no MFA and no access keys yet** |
| Customer-managed policy | `TraceLensLightsailOperator`, source [iam/tracelens-operator-policy.json](iam/tracelens-operator-policy.json). Lightsail inventory reads in every region (to detect stray resources); everything else only when `aws:RequestedRegion` = `ap-southeast-2`: the reads, create/attach/import/ports used by `provision.sh`, start/stop/reboot, metrics, alarms and contact methods, and the teardown deletes. No IAM, EC2, ECR, database, load balancer, bucket or snapshot creation, and no `GetInstanceAccessDetails` |
| AWS managed policies | `SignInLocalDevelopmentAccess` (needed by `aws login`), `IAMUserChangePassword` |

Validation done as root: Access Analyzer `validate-policy` returned no findings. The IAM policy simulator on the user returned **allowed** for the 11 Sydney operations the scripts use and for `signin:AuthorizeOAuth2Access`/`CreateOAuth2Token`. It returned **implicitDeny** for create/delete in `us-east-1`, and for `iam:CreateUser`, `iam:CreateAccessKey`, `iam:AttachUserPolicy`, `ec2:RunInstances`, `ecr:CreateRepository`, `rds:CreateDBInstance`, Lightsail databases, load balancers, buckets and snapshots, and `GetInstanceAccessDetails`.

**Manual steps (interactive; need the account owner):**

1. **Enable MFA on the root user:** AWS console as root → account name (top right) → *Security credentials* → *Multi-factor authentication* → *Assign MFA device*.
2. **Give the operator console access:** IAM → Users → `tracelens-operator` → *Security credentials* → *Console access: Enable* → custom password. Then, on the same tab, *Assign MFA device*.
3. **Sign in as the operator on the Mac** (use the account ID and `tracelens-operator`, not the root email):
   ```bash
   ~/aws-cli/aws login --profile tracelens-operator --region ap-southeast-2
   bash deploy/lightsail/iam/validate-operator.sh tracelens-operator
   ```
   The script makes read-only calls (identity, instance, static IP, port states, metrics) and expects IAM, EC2 and out-of-region writes to be denied. It creates nothing.
4. ✅ **Done 2026-12-08:** the owner completed steps 2–3, and the real `validate-operator.sh` run reported **9 passed, 0 failed; operator identity OK**. `aws sts get-caller-identity --profile tracelens-operator` returns `user/tracelens-operator`. All AWS work since then uses `--profile tracelens-operator` (region `ap-southeast-2`). Step 1 (root MFA) is the owner's to confirm.
5. When it reports `operator identity OK`, use `AWS_PROFILE=tracelens-operator` for `provision.sh` and the teardown commands, and stop signing in as root for routine work. Root access is not removed; keep it, with MFA, for account-level tasks.

## 1. Provision (idempotent; reuses existing `tracelens-*` resources)

```bash
bash deploy/lightsail/provision.sh            # inventory + plan, no changes
bash deploy/lightsail/provision.sh --apply    # creates or reuses instance, static IP, key, firewall (PAID)
```

## 2. Deploy

`ship-image.sh` deploys the newest verified release in `outputs/api/release/` (override with `RELEASE=<12-char tag>`). It refuses to run if any image input (`server/`, `src/`, `frontend/`, `Dockerfile`, requirements…) differs between the release's build commit and `HEAD`, or is uncommitted. It checks the archive SHA-256 on both ends and requires the loaded image ID to equal the verified one. On a fresh instance, `setup-instance.sh` runs as the Lightsail launch script; Lightsail runs launch scripts with `/bin/sh`, so the script re-executes itself under bash (the first launch failed with `set: Illegal option -o pipefail` before this fix, and was completed by running `sudo sh /tmp/setup-instance.sh` once over SSH).

```bash
IP=<static ip printed by provision.sh>
ssh -i ~/.ssh/tracelens-lightsail ubuntu@$IP 'cloud-init status --wait && docker compose version && swapon --show'
bash deploy/lightsail/ship-image.sh $IP       # verifies the same image ID remotely, writes .env, installs the watchdog cron, starts Compose
ssh -i ~/.ssh/tracelens-lightsail ubuntu@$IP 'cd /opt/tracelens && docker compose ps && docker compose logs caddy | grep -i certif'
```

### Change the configuration (same image)

```bash
bash scripts/verify_routing.sh <deployed-tag>     # rehearse locally
bash deploy/lightsail/apply-config.sh $IP
```

`apply-config.sh` copies `Caddyfile`, `compose.yaml` and `healthwatch.sh`. On the instance it validates them, saves the current ones to `/opt/tracelens/backups/<UTC time>/`, waits for a gap between watchdog runs, applies them, and checks TraceLens, CareerOS and the root over HTTPS. If a check fails it restores the backup. Caddy runs with `admin off`, so it is restarted rather than reloaded (every site, about 1 s). The app restarts only if its Compose settings changed (about 25 s).

`ship-image.sh` also copies these files but does **not** restart Caddy, so a changed `Caddyfile` needs `apply-config.sh`.

Roll back the configuration on the instance (the backup path is printed by the apply step and kept in `releases.log`):

```bash
/opt/tracelens/apply-config.sh --rollback /opt/tracelens/backups/<UTC time>
```

`backups/20261221T034312Z` is the layout with TraceLens at `/` and CareerOS at `/careeros/`.

## 3. Verify (from the Mac, TLS validation always on)

```bash
bash tests/e2e/verify_public.sh $IP
```

This checks:
- certificate trust in macOS curl, Python (certifi) and Chrome;
- the HTTP→HTTPS redirect, and that port 8502 is closed;
- every public route, including CareerOS and the root redirect;
- all API checks and baseline predictions;
- the browser journey;
- the in-flight cap and rate limit;
- `docker compose restart` recovery, and that the same certificate is served afterwards;
- server memory and CPU snapshots.

Then record the Lightsail CPU and burst metrics for the test window:

```bash
for m in CPUUtilization BurstCapacityPercentage BurstCapacityTime; do
  aws lightsail get-instance-metric-data --region ap-southeast-2 --instance-name tracelens-1 --metric-name $m \
    --period 300 --start-time $(date -u -v-2H +%FT%TZ) --end-time $(date -u +%FT%TZ) --unit $( [ $m = BurstCapacityTime ] && echo Seconds || echo Percent ) \
    --statistics Maximum Average --query 'metricData[].[timestamp,average,maximum]' --output text; done
```

## Co-hosted CareerOS at /careeros/

Since 2026-12-16 this instance also serves **CareerOS** at `https://<ip>/careeros/`. It is a separate project with its own image, settings and secrets, in `/opt/careeros`, and is documented in the CareerOS repository (`docs/DEPLOYMENT.md`).

- **Shared part:** the `/careeros` block in `Caddyfile`, with its own security headers. TraceLens's headers apply only to TraceLens's routes.
- **Network:** CareerOS joins the `tracelens_default` network and publishes no port. Before `docker compose down` here, run `cd /opt/careeros && docker compose stop`, because the network has CareerOS attached. `docker compose up -d` and `ship-image.sh` are unaffected.
- **Memory:** CareerOS is capped at 320 MiB, with `oom_score_adj: 500` so the kernel stops it before TraceLens.
- **Detach CareerOS:** delete the block between `---- CareerOS` and `---- end CareerOS ----` in `Caddyfile`, run `apply-config.sh`, then `cd /opt/careeros && docker compose stop`. Re-attach with `apply-config.sh --rollback <backup>`.
- **Do not use CareerOS's `rollback-route.sh` or `apply-route.sh`.** They were written for the layout before 2026-12-21, with TraceLens at `/`. The files they restore are now in `/opt/tracelens/backups/pre-subpath-layouts/`, so both scripts stop without changing anything. CareerOS's own `rollback-app.sh` (its image only) still works.

## Operations

| Task | Command (on the instance, in `/opt/tracelens`) |
|---|---|
| Status | `docker compose ps` · `journalctl -t tracelens-healthwatch -n 12 --no-pager -o cat` |
| Logs | `docker compose logs -f --tail 100` (json-file rotation 10 MB × 3 per container) |
| Restart | `touch .maintenance && docker compose restart; rm -f .maintenance` (the flag stops the watchdog "recovering" containers you are restarting; containers also restart on crash/reboot: `restart: unless-stopped`, Docker enabled at boot) |
| Release a new version | On the Mac: commit → `docker compose build` → `bash scripts/verify_docker.sh` → `bash deploy/lightsail/ship-image.sh $IP` |
| Roll back | `releases.log` lists previous tags. `touch .maintenance; sed -i 's/^TRACELENS_TAG=.*/TRACELENS_TAG=<previous tag>/' .env; docker compose up -d; rm -f .maintenance` (older images stay loaded until pruned). For the first release there is no earlier image: roll back by shipping an earlier verified archive with `RELEASE=<tag> bash deploy/lightsail/ship-image.sh 16.178.65.23` |
| Disk clean-up | `docker image prune -a --filter until=168h` keeps the running image but **also deletes the tagged rollback image** once it is a week old. Prefer `docker image prune` (untagged images only) unless the disk is short; the watchdog logs disk use. If the rollback image is removed, its archive remains on the Mac |
| Your home IP changed (SSH refused) | Re-run `bash deploy/lightsail/provision.sh --apply` (it updates the SSH rule to your current IP), or use the Lightsail console's browser SSH |

### Watchdog (`healthwatch.sh`, cron every 5 min, logs to `journalctl -t tracelens-healthwatch`)

| Layer | Detects | Action |
|---|---|---|
| APP | Docker health of `tracelens`: missing, exited, unhealthy | Re-checks after 60 s; if still failing, restarts **only the app**, at most 3 restarts per 6 h (state in `.healthwatch-restarts`), then logs `ESCALATE` and stops restarting |
| EDGE | Caddy container down; HTTPS readiness via `127.0.0.1:443` with full verification, classified by curl exit code (TLS/certificate 35/51/53/54/58/59/60/…, refused 7, timeout 28, proxy HTTP error) | Restarts Caddy only if its container is not running (same budget). TLS, certificate, timeout and proxy errors are **logged, never restarted** |
| CERT | Hours left on the served certificate; under 48 h also probes the Let's Encrypt API | Logs whether the CA is reachable from the host. Never restarts anything |
| Host | disk ≥ 85 %, available memory, load | Logged |

`MAINTENANCE` in the log means the `.maintenance` flag was present; `TRANSIENT` means a failure cleared within the 60 s re-check. Scenario tests: `tests/deploy/test_healthwatch.sh` (19 checks, stubbed Docker/curl/openssl).

### Alerting (what reaches a person)

| Layer | Mechanism | Covers | Cost | Status |
|---|---|---|---|---|
| On-host heartbeat | `healthwatch.sh` pings `TRACELENS_HEARTBEAT_URL` (Healthchecks.io free "Hobbyist" plan, 20 checks) on every OK run, or `<url>/fail` with the summary line otherwise. Healthchecks.io emails when it gets `/fail` **or when pings stop** (host down, cron broken, network cut) | app health, local HTTPS with full verification, certificate under 48 h, restart escalation, disk; silence = host/cron down | free | ✅ **Active since 2026-12-09.** Owner-confirmed: a deliberate `/fail` signal (01:27:02 UTC) produced a "down" email received at 12:27 AEDT and a down state on the dashboard; scheduled success pings resumed at 01:30:03 UTC |
| External probe | `.github/workflows/uptime.yml`: hourly from GitHub's runners, `/tracelens/api/ready` over HTTPS with normal validation, plus issuer/IP SAN and fail under 48 h left. A failed run emails the person who last changed its cron line, if Actions notifications are on | public reachability and public trust from outside AWS | free (public repository) | On `main` since 2026-12-10. Manual runs: normal ✅, simulated failure ❌ (as intended), normal ✅. Failure email **received (owner-confirmed)**. Scheduled: 9 successful runs 2026-12-10 → 2026-12-16, but only every 6–16 h, not hourly. **Not dependable hourly monitoring**; the heartbeat is the primary alert path |
| Journal | `journalctl -t tracelens-healthwatch` | everything above | free | ✅ active, but notifies nobody |

Free tiers checked 2026-12-08: UptimeRobot's free plan does not check certificates or alert on expiry; Better Stack's docs say certificate-expiration alerts need a paid plan. Neither is used.

**Heartbeat setup (done 2026-12-09) and maintenance.** The ping URL is a secret: it lives only in `/opt/tracelens/.env` (mode 600, owner `ubuntu`) as `TRACELENS_HEARTBEAT_URL`. It is never in Git, the PR, shell history, process arguments (curl reads it on stdin) or logs (the journal records only `HEARTBEAT sent success|fail signal`).

| Task | Command (run in your own terminal) |
|---|---|
| Set or replace the URL (hidden prompt; keeps every other `.env` setting) | `ssh -t -i ~/.ssh/tracelens-lightsail ubuntu@16.178.65.23 /opt/tracelens/heartbeat.sh set` |
| Is it configured? (never shows the URL) | `ssh -i ~/.ssh/tracelens-lightsail ubuntu@16.178.65.23 /opt/tracelens/heartbeat.sh status` |
| Test the alert path (the website keeps running) | `… /opt/tracelens/heartbeat.sh test-fail`, confirm the email, then `… heartbeat.sh success` or wait ≤ 5 min for the watchdog |
| Pause alerts for planned downtime | Use *Pause* on the Healthchecks.io dashboard; the `.maintenance` flag pauses restarts, not pings |

If the URL is ever exposed, regenerate the check's ping URL on Healthchecks.io and run `heartbeat.sh set` again.

**External probe test (after merge):** *Actions → Public uptime and certificate → Run workflow* with `simulate_failure` ticked; confirm the failure email, then run it again unticked.

**Lightsail metrics:** the Lightsail console's instance metrics (CPU, burst capacity, network, status checks) are included in the plan. Email alarms would need a contact method and `put-alarm`; they aren't created, because they cover instance health only, not the certificate.

## Teardown (stops all charges)

```bash
export AWS_PROFILE=tracelens-operator PATH="$PATH:$HOME/aws-cli"   # after `aws login --profile tracelens-operator`
aws lightsail delete-instance     --region ap-southeast-2 --instance-name tracelens-1
aws lightsail release-static-ip   --region ap-southeast-2 --static-ip-name tracelens-ip   # unattached static IPs are not free
aws lightsail delete-key-pair     --region ap-southeast-2 --key-pair-name tracelens-admin
aws lightsail get-instances --region ap-southeast-2 --query 'instances[].name'; aws lightsail get-static-ips --region ap-southeast-2 --query 'staticIps[].name'   # expect []
aws lightsail get-instance-snapshots --region ap-southeast-2 --query 'instanceSnapshots[].name'                                                              # delete any listed
```

## Known limits

- The certificate covers the IPv4 address only. The instance also has a public IPv6 address (`2406:da1c:1a85:1600:a911:a26:d998:b25f`), which would show a name-mismatch error; only the IPv4 URL is published.
- The initial deployment used the root user via `aws login`. Since 2026-12-08, operations use the scoped `tracelens-operator` identity (`--profile tracelens-operator`).

- Single instance and a single worker: there is no redundancy, and analyses run one at a time. At most 2 can be in flight (running + queued); anything more gets 429. Each client is limited to 20 analyses per minute.
- Uploads are held only for the request (in memory, or a temporary file over 1 MB that is deleted afterwards) and are not stored. Caddy and app access logs contain client IPs and paths, and they rotate.
- An IP-address certificate is tied to the static IP. Adding a domain later means setting `TRACELENS_SITE_ADDRESS` to the domain (the `shortlived` profile also works for domains).
- This is a research prototype. The UI's disclaimers apply.
