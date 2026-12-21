# TraceLens — Build Status

**Last updated:** 2026-12-21. **Technical status: COMPLETE** (release `97334810d4ec` deployed; PRs #1 and #2 merged, `main` at `92f95f0`; scheduled uptime runs and two automatic production certificate renewals verified; see [COMPLETION_RECORD.md](COMPLETION_RECORD.md)). Publication and licence decisions remain unresolved · **v1.1 deployed and publicly verified at <https://16.178.65.23/tracelens/>** (at `/` until 2026-12-21) (Let's Encrypt certificate for the IP address; no domain).

| Area | Status |
|---|---|
| M1: native CPU inference on the Intel Mac | ✅ |
| M2: Docker image, browser + API verification, PR | ✅ [PR #1](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/pull/1) squash-merged into `main` as `a9cbe50` (2026-12-10) |
| M3: public-demo guards, IP certificate configuration, production Compose rehearsal | ✅ |
| M4: v1.1: `server/` package, new UI, request-state fixes, accessibility, smaller image, CI, watchdog | ✅ verified locally (pytest 36, API 31/31, browser 51/51, request behaviour 11/11, axe 0 violations) |
| M4: Lightsail provisioning (Sydney) | ✅ `tracelens-1` + static IP `16.178.65.23` |
| M4: public verification with normal certificate validation | ✅ `tests/e2e/verify_public.sh 16.178.65.23` → ALL PASSED (2026-12-07 17:20 AEDT, release `28a5744b7923`) |
| Release `97334810d4ec` (corrected result wording) | ✅ deployed 2026-12-10 03:34 UTC with `ship-image.sh`; bounded public smoke checks passed (API 31/31, browser 54/54); see below |
| Move to `/tracelens/` | ✅ applied 2026-12-21 03:46 UTC with the same image; `verify_public.sh` → ALL PASSED (API 31/31, browser 56/56). PR #5 merged as `40cdacf`; the updated uptime workflow then passed on `main`, and the temporary root `/api/*` URLs were removed at 04:21 UTC. `/guardianswarm/` is reserved |
| Documentation PR #2 | ✅ squash-merged into `main` as `92f95f0` (2026-12-10 04:02 UTC); CI on `main` passed. Branches `tracelens/dev` and `tracelens/deploy-97334810d4ec` deleted after content comparison showed both fully preserved in `main` |

Details: [EVIDENCE.md](EVIDENCE.md) · Operations, rollback, teardown: [deploy/lightsail/RUNBOOK.md](../deploy/lightsail/RUNBOOK.md) · Study list: [LEARNING_BACKLOG.md](LEARNING_BACKLOG.md)

---

## What is deployed (provenance)

| Item | Value |
|---|---|
| Public URL | `https://16.178.65.23/tracelens/` (HTTP redirects with 308; `/` redirects here with a temporary 302). All paths: RUNBOOK "Public paths" |
| Deployed | 2026-12-10 03:34 UTC (`releases.log`: `28a5744b7923 -> 97334810d4ec`) |
| Source revision of the image (build identity) | `97334810d4ec065473439b6195d3ad6e90aff057` (branch `tracelens/dev`), the commit the image was built and verified from |
| Merged source on `main` | `a9cbe50d7d36417de518a97302b192323769c89f` (squash merge of PR #1). Its image inputs (`api_server.py`, `server/`, `src/`, `frontend/`, `Dockerfile`, `.dockerignore`, requirements) are identical to `97334810d4ec`; the only other differences are documentation. The image was **not** rebuilt from the squash commit |
| Image | `tracelens:97334810d4ec`, ID `sha256:a3a6f68db4c9bc6e57aaebafeda996c4e9d9bfc529fc91eedd6fd10fe0bc4ac8`, 1.70 GiB, OCI label `org.opencontainers.image.revision` = `97334810d4ec…` |
| Release archive | `outputs/api/release/tracelens-97334810d4ec.tar.gz` (not in Git), 421,025,713 bytes, SHA-256 `91701eba90be80aa47afdccec5010ef39ce20753bbbd2c9c381bead39e718ac9`. Checked on the Mac and on the instance; the loaded image ID matched |
| Local verification of that image | `outputs/api/docker_verify_20261210_135255` |
| Public smoke checks | `outputs/api/public_smoke_20261210_143435` (git-ignored) |
| **Rollback** | Previous release `tracelens:28a5744b7923` (ID `sha256:4eb2b214…`) is still loaded on the instance, and its archive (SHA-256 `55e52480…`) is on the Mac. Roll back with RUNBOOK "Operations → Roll back" (`TRACELENS_TAG=28a5744b7923`) |
| Checkpoints | `deit_tiny_detector.pt` (SHA-256 `40a30bf1…`), `deit_region_calibrated.pt` (`e34135ce…`), unchanged; thresholds unchanged |
| Proxy | `caddy:2.11.9-alpine`, Let's Encrypt production, `shortlived` profile |

## AWS resources (account ****8125, ap-southeast-2)

| Resource | Name / ID | Notes |
|---|---|---|
| Instance | `tracelens-1` (`i-0dc63fb2cc7543084`), bundle `small_3_2`, Ubuntu 24.04, ap-southeast-2a | Created 2026-12-07 17:15 AEDT. 2 GB, 2 vCPU, 60 GB, 1,536 GB transfer (API-verified) |
| Static IP | `tracelens-ip` = `16.178.65.23` | Free while attached |
| SSH key pair | `tracelens-admin` (fingerprint `fa:11:c3:b7:…:07:c3`) | Private key only at `~/.ssh/tracelens-lightsail` on the admin Mac; not in Git |
| Firewall | 80/443 from anywhere (IPv4 + IPv6); 22 from the admin IP/32 + `lightsail-connect` | |

Nothing else was created: no ECR, database, load balancer, snapshot, domain, alarm or access key. Before creation there were no Lightsail resources in any enabled region.

## Cost (A$50/month limit)

US$12.00 + 10% GST = US$13.20 ≈ **A$20.1/month** at 1.52 AUD/USD, plus ≈ A$0.6 if the card charges a ~3% foreign-transaction fee. **Expected ≈ A$20–21/month.** Assumptions and sources: RUNBOOK "Cost estimate".

## Release closeout (2026-12-08)

| Item | Status |
|---|---|
| Public HTTPS from the admin Mac, normal validation | ✅ curl (system trust) and Python/certifi strict: issuer Let's Encrypt `YE1`, SAN `IP Address:16.178.65.23`, expires **2026-12-13 21:21:51 UTC (14 Dec 08:21 AEDT)**; `/api/health` and `/api/ready` 200. A mismatch seen from another tool's *proxied* environment is inconclusive (an intercepting proxy may present its own certificate or a different address) and is not evidence of an origin fault |
| Production certificate renewal | ✅ **Automatic renewal verified (2026-12-16).** Caddy renewed automatically on 2026-12-10 13:56:49 UTC (serial `05988765…`, expires 2026-12-17 04:58:13 UTC) and 2026-12-13 22:36:46 UTC (serial `05BD4589…`, valid until 2026-12-20 13:38:13 UTC, served now with normal validation). No renewal errors; no restart; each certificate was issued while the previous one was valid ([EVIDENCE.md](EVIDENCE.md) "Final closeout checks"). *Historical, before renewal:* (re-checked 2026-12-10 04:03 UTC: same certificate, serial `06601630…`, expiry 2026-12-13 21:21:51 UTC; Caddy log shows only ARI refreshes, no errors). ARI window 2026-12-10 12:15–15:26 UTC; Caddy's latest selection 14:04:38 UTC (11 Dec 01:04 AEDT), from its renewal-info fetch at 03:16:42 UTC. **Check on 11 Dec 2026** with the commands in RUNBOOK "Certificate renewal: production follow-up". Renewal has only been *observed* on the Pebble test server |
| Expiry/health alerts reaching a person | ✅ **Heartbeat active and tested (2026-12-09).** Watchdog → free Healthchecks.io check (period 5 min, grace 10 min, email). Real success ping accepted; a deliberate failure signal produced a "down" email that the owner **confirmed receiving at 12:27 AEDT**, and a down state on the dashboard; scheduled success pings resumed at 01:30 UTC. External GitHub probe (`uptime.yml`): on `main` since 2026-12-10. Manual runs passed, a deliberate failure run failed as intended, and its failure email was **confirmed received by the owner**. ✅ Scheduled runs verified: 9 successful runs with event `schedule` from 2026-12-10 18:15 to 2026-12-16 05:56 UTC. GitHub ran them only sparsely, 6–16 h apart instead of hourly, so this is **not dependable hourly monitoring**. The watchdog and heartbeat remain the primary alert path |
| Scoped non-root AWS identity | ✅ `tracelens-operator` validated by a real sign-in on 2026-12-08 (`validate-operator.sh`: 9 passed, 0 failed); all AWS work now uses `--profile tracelens-operator`. Root MFA: excluded from this closeout at the owner's request |
| SSH from the admin Mac | ✅ Restored 2026-12-08 and again 2026-12-10 (the home IP changed both times): only the port 22 source was replaced with the admin's current IPv4 /32, plus Lightsail browser SSH; 80/443 rules unchanged; SSH is never open to everyone |
| Licensing | ❌ No licence chosen; ownership under the UTS 32040 terms unconfirmed. Upstream licence statements verified at the matched revisions and attribution added ([ATTRIBUTION.md](../ATTRIBUTION.md)) on 2026-12-09; open questions in [LICENSING.md](LICENSING.md) part C |
| Watchdog | Safeguards unchanged. The 2 restarts recorded by the test race were left to expire from the 6 h budget (not reset) |
| Evaluation | ✅ Stage 1 clean evaluation reproduced; Stage 1 perturbation sensitivity measured; Stage 2 clean validation (reproduced) and test evaluation complete (2026-12-09). Stage 2 perturbation testing and confidence intervals **not performed — outside this release's scope**. No retraining in this release. Model cards: [Stage 1](MODEL_CARD_STAGE1.md), [Stage 2](MODEL_CARD_STAGE2.md); audit: [RESEARCH_AUDIT.md](RESEARCH_AUDIT.md) |

## Known issues and limits

1. **Root user:** the initial deployment used root through `aws login` (temporary credentials; no access keys exist). Since 2026-12-08 operations use the validated `tracelens-operator` identity.
2. The IP certificate lasts ~6 days and covers **IPv4 only**. The instance is also reachable on IPv6, where browsers would get a name-mismatch error; nobody is pointed at the IPv6 address.
3. The watchdog restarted both containers once during the deliberate `docker compose restart` test (a race with the manual restart, logged as `RECOVER`). Fixed afterwards: restarts now need the failure to persist for 60 s, and a `.maintenance` flag pauses the watchdog during manual operations (14/14 scenario tests). The fixed script is installed on the instance.
4. Cloud latency (warm median 2.0–2.3 s per analysis) was measured with almost no CPU burst credit on a new instance. Sustained throughput has **not** been measured; a single worker processes one analysis at a time.
5. ✅ Resolved 2026-12-16: production certificate renewal is verified (two automatic renewals). Remaining limits: the GitHub probe runs sparsely, and public HTTPS availability between checks hasn't been measured. The watchdog checks HTTPS from the instance every 5 minutes.
6. No licence has been chosen, and the ownership of the research code and checkpoints is unconfirmed ([LICENSING.md](LICENSING.md)).
7. ✅ Resolved 2026-12-10: the corrected result wording is deployed with release `97334810d4ec` and confirmed in the served bundle.
8. The README screenshots (`docs/screenshots/`) predate the wording change; they still show "Authentic"/"Probability map"-era labels. They weren't replaced because they contain dataset-derived images. Since the 2026-12-10 closeout the README labels them as historical; regenerating them is excluded from this release.

## Release `97334810d4ec` (verified locally 2026-12-10, deployed 2026-12-10 03:34 UTC)

| Item | Value |
|---|---|
| Source commit | `97334810d4ec065473439b6195d3ad6e90aff057` (branch `tracelens/dev`) |
| Image | `tracelens:97334810d4ec`, ID `sha256:a3a6f68db4c9bc6e57aaebafeda996c4e9d9bfc529fc91eedd6fd10fe0bc4ac8` |
| Archive | `outputs/api/release/tracelens-97334810d4ec.tar.gz` (not in Git), SHA-256 `91701eba90be80aa47afdccec5010ef39ce20753bbbd2c9c381bead39e718ac9` |
| Verification | pytest 142 passed; frontend lint + build; `verify_docker.sh` all passed (API 31/31 before and after restart, browser 54/54 incl. axe light/dark, request behaviour 11/11); layout check light/dark/390 px 21/21. Details: [EVIDENCE.md](EVIDENCE.md) "Release candidate v1.1 + wording corrections" |
| Production | Deployed after PR #1 was merged (`a9cbe50`). Public smoke checks: [EVIDENCE.md](EVIDENCE.md) "Deployment of release 97334810d4ec" |
| Attribution link | `…/blob/main/ATTRIBUTION.md` returns 200 since the merge |

## Release blockers vs follow-up (2026-12-09)

Merging PR #1 doesn't newly publish anything: the repository is public, and the checkpoints have been on `main` since before v1.1. "Blocker" here means something that must be settled before v1.1 is announced as a finished public portfolio release.

**Release blockers**
1. ✅ **Production certificate renewal observed** (2026-12-10 and 2026-12-13, automatic; verified 2026-12-16).
2. **Ownership and permission** to publish the project's code and checkpoints as this portfolio under the UTS 32040 subject terms and any partner agreement (LICENSING.md part C, first row). The owner did the work alone; legal ownership still depends on those terms.
3. **Dataset provenance and licence obligations** for the public checkpoints and the 55 committed dataset-derived images. The owner states the sources (`TheKernel01/Tiny-GenImage`, `Coxy7/X-AIGD`); ClearML file hashes match upstream Tiny-GenImage from `6fe130484ab9` and X-AIGD from `8f012bc35e4f` (post-fix `labeled_test`), checked 2026-12-09 without downloading data. The cards at those revisions state CC BY-NC-SA 4.0 and CC BY 4.0 (verified 2026-12-09); X-AIGD attribution for the committed images is now in ATTRIBUTION.md. Still open: NC/SA effect on the weights, generator-output terms, ImageNet terms (LICENSING.md part C).

**Follow-up (not release-blocking)**
- Licence choice per layer (LICENSING.md part D); until then the default "all rights reserved" applies.
- Evaluation record (RESEARCH_AUDIT.md), complete for this release. Step 1, the clean Stage 1 baseline, **reproduced on 2026-12-09** ([outputs/baseline_reproduction/](../outputs/baseline_reproduction/README.md)). Steps 2–4 are done: the protocol is fixed ([ROBUSTNESS_PROTOCOL.md](ROBUSTNESS_PROTOCOL.md)), `--perturbation` is implemented, and the **Stage 1 robustness matrix ran on 2026-12-09** (15/15 conditions; [outputs/robustness/stage1/](../outputs/robustness/stage1/README.md); findings in [REPORT_RESULTS.md](REPORT_RESULTS.md)). The **Stage 2 clean evaluation** of the deployed region model also ran on 2026-12-09: validation reproduced the record exactly, and these are the first test results ([outputs/stage2_clean_evaluation/](../outputs/stage2_clean_evaluation/README.md)). **Stage 2 perturbation testing and confidence intervals were not performed; they are outside this release's agreed scope.** No model, threshold or protocol was changed.
- ✅ Wording-correction release `97334810d4ec` deployed 2026-12-10. Additional research (Stage 2 perturbations, confidence intervals, retraining) is outside this release's scope.
- Open licence and publication questions: the seven rows in [LICENSING.md](LICENSING.md) part C (UTS ownership terms; NC/SA effect on the Stage 1 weights and the Kaggle original's terms; Tiny-GenImage real-image source; CC BY notice form for the Stage 2 weights; generator output terms for the committed images; ImageNet terms and timm revision; whether to keep redistributing the weights). No licence has been chosen.
- External GitHub uptime probe (`uptime.yml`, on `main` since 2026-12-10 03:13 UTC):
  - **Manual runs** (2026-12-10): normal ✅, `simulate_failure` ❌ as intended (only the simulated step failed), normal ✅ ([EVIDENCE.md](EVIDENCE.md) "External uptime workflow: manual runs").
  - **Failure-notification email:** received (owner-confirmed) for the deliberate failure run 48466902533.
  - **Scheduled runs:** verified 2026-12-16: 9 successful runs with event `schedule` from 2026-12-10 18:15 to 2026-12-16 05:56 UTC. GitHub ran them only sparsely, 6–16 h apart instead of hourly, so this is **not dependable hourly monitoring** (EVIDENCE.md "Final closeout checks").
- Root MFA confirmation: excluded from this closeout at the owner's request (security hygiene, independent of the release).
- IPv6 certificate coverage, sustained-capacity measurement, the single instance (Known issues).

## Owner actions

1. ✅ Done 2026-12-16: production renewal verified. From now on, act only on an alert: if fewer than 48 h remain without renewal, follow RUNBOOK "Certificate renewal: production follow-up"; don't force issuance repeatedly.
2. ✅ Done 2026-12-09: Healthchecks.io heartbeat set up and its failure email confirmed.
3. Root MFA: excluded from this closeout at the owner's request.
4. Make the licensing decisions in [LICENSING.md](LICENSING.md).
5. ✅ Evaluations for this release are complete ([RESEARCH_AUDIT.md](RESEARCH_AUDIT.md)); further research is outside the release scope.
6. ✅ PR #1 merged (`a9cbe50`); uptime workflow manual runs done. Failure email for run 48466902533 confirmed received. ✅ Scheduled runs verified 2026-12-16 (sparse; see above).
