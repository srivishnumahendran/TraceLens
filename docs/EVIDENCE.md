# TraceLens — Verification Evidence

The raw results behind [BUILD_STATUS.md](BUILD_STATUS.md). Every row below was produced by a command that was actually run. A check that was not run is marked **NOT RUN**. Nothing here is estimated or copied from elsewhere, except the baseline, which is the recorded SageMaker output named below. Sections are in chronological order: **the deployed release is described in "Milestone 4" at the end**; the AWS "NOT RUN" rows under Milestone 3 were superseded by it.

## Environment

| Item | Value |
|---|---|
| Host | MacBook Pro, Intel x86_64, 12 logical CPUs, 32 GB RAM, macOS 15.7.9 |
| Native Python stack | Python 3.12.7 · torch 2.2.2 (CPU) · torchvision 0.17.2 · timm 1.0.3 · numpy 1.26.4 · fastapi 0.165.2 · uvicorn 0.55.0 |
| Frontend toolchain | Node 24.20.0 · npm 11.19.0 · Vite 7 · React 19 |
| Browser | Google Chrome (installed), driven headless by playwright-core 1.49.1 |
| Docker runtime | Docker Desktop: Engine 29.10.1 (linux/amd64), Compose v5.8.1; Docker VM with 12 CPUs and 7.75 GiB. The CLI is at `/Applications/Docker.app/Contents/Resources/bin` (not on the default PATH) |
| Docker image (built and verified) | `node:24.20.0-bookworm-slim` → `python:3.12.16-slim-bookworm` · torch 2.8.0+cpu · torchvision 0.23.0+cpu (70 pinned packages up to M3; **44** from v1.1, after lazy imports removed datasets, pyarrow, scikit-learn and qwen-vl-utils from the CPU path) |

### Checkpoints used for inference

| File | Bytes | SHA-256 | `strict=True` | `weights_only=True` |
|---|---|---|---|---|
| `checkpoints/deit_tiny_detector.pt` | 22,164,633 | `40a30bf116466afcd6a402e2d51b61607f69f811fa46b351bfe6459082858127` | ✅ | ✅ |
| `checkpoints/deit_region_calibrated.pt` | 22,614,239 | `e34135cec2b346050e9c35831e121566318af95969dfdd200d89974045dbc5fc` | ✅ | ✅ |

Both are real zip-format PyTorch files (the header starts with `PK`), not Git LFS pointers. They are byte-identical to the copies in the GitHub repo.

## Baseline and tolerance

**Baseline:** `outputs/vlm/step78_live_crops/summary.json`, recorded on SageMaker (NVIDIA GPU, torch 2.8).

**Rule** (implemented in `tests/e2e/verify_api.py`):
- `verdict`, `artifact_category` and `evidence_regions` must match exactly.
- `ai_probability` and `artifact_score` must satisfy |Δ| ≤ **1e-3**. Any |Δ| above 1e-4 is reported as a warning.

**Why 1e-3:**
- The observed GPU→CPU drift is 1e-7 to 8e-7. That's normal float32 reordering across 12 transformer blocks.
- Linux torch 2.8 (MKL/oneDNN kernels) may differ from macOS torch 2.2.2 (Accelerate) by more than the GPU→CPU drift, so the bound leaves about 1000× headroom.
- The bound stays far below every decision margin in the baseline. The smallest margin is image_0, at |0.0784 − 0.5141| = 0.436. A passing result therefore cannot hide a flipped verdict.
- Any drift is reported numerically and never rounded away.

## Native results (Intel Mac) — 2026-12-07

### API checks: `python3 tests/e2e/verify_api.py http://127.0.0.1:8502` → 31 PASS / 0 FAIL / 0 WARN

| Check | Result | Detail |
|---|---|---|
| Liveness `/api/health` | PASS | 200; `vlm_enabled:false`, `cuda_available:false` |
| Readiness `/api/ready` | PASS | 200; `cv_loaded:true` |
| `GET /`, JS bundle, CSS bundle, favicon | PASS | 200 each; `text/html`, `text/javascript`, `text/css`, `image/svg+xml` |
| image_17 verdict / category / regions | PASS | AI-generated / Edge / shape inconsistency / 1 (all match) |
| image_17 ai_probability | PASS | 0.9669130 vs 0.9669133, Δ = 2.4e-7 |
| image_17 artifact_score | PASS | 0.9620970 vs 0.9620969, Δ = 1.2e-7 |
| image_0 verdict / category / regions | PASS | Authentic / Symbol / text inconsistency / 0 (all match) |
| image_0 ai_probability | PASS | 0.0783802 vs 0.0783798, Δ = 4.0e-7 |
| image_0 artifact_score | PASS | 0.7367669 vs 0.7367661, Δ = 7.7e-7 |
| Evidence images returned as PNG data URIs | PASS | both images |
| 5 warm requests | PASS | 1.332, 1.309, 1.310, 1.315, 1.330 s |
| VLM requested on a VLM-disabled server | PASS | 200 with CV results plus `vlm_error` "Experimental VLM is disabled on this server (CPU deployment)…" |
| `text/plain` upload | PASS | 415 "Upload a PNG, JPEG or WebP image" |
| Empty file | PASS | 400 "The uploaded image is empty" |
| Corrupt PNG bytes | PASS | 400 "Cannot decode the uploaded image" |
| 21 MB upload | PASS | 413 "Image exceeds the 20 MB limit" |
| 5000×5000 PNG (25 MP) | PASS | 413 "Image has too many pixels (20 million maximum)" |
| Missing `file` field | PASS | 422 |
| Still healthy after invalid inputs | PASS | 200 |

### Liveness vs readiness (native)

| Scenario | Observation |
|---|---|
| Warm-up **off**, before any request | `/api/health` 200 at about 5 s after launch; `/api/ready` **503** `{"state":"not_started","cv_loaded":false}` |
| Warm-up off, after the first `/api/analyze` | `/api/ready` 200 `{"state":"ready","cv_loaded":true}` |
| Warm-up **on** (`TRACELENS_WARMUP=1`) | `/api/health` 200 while `/api/ready` was 503 `{"state":"warming_up"}`; ready about 6 s after launch; warm-up inference 0.369 s (256×256 grey image) |

### Latency and memory (native)

Measured with `curl` from the host and `ps -o rss`, using sample image_17 (1248×832 PNG, 1.22 MB).

| Measurement | Value |
|---|---|
| Process start → liveness | ~5 s (warm OS file cache; the first-ever import in Milestone 1 took ~49 s with a cold cache) |
| Cold first `/api/analyze` (warm-up off; includes model load) | 1.64 s |
| First user request after warm-up | 1.37 s |
| Warm requests (6 sequential, warm-up off) | 1.32, 1.31, 1.31, 1.30, 1.30 s |
| Server-reported `inference_seconds` (warm) | ~1.26 s |
| Browser round trip, click → rendered result | 1.6–2.3 s across 3 runs |
| RSS idle, before the models load | 419 MB |
| RSS after the first inference | 633 MB |
| RSS after 6 inferences | 697 MB |

These RSS figures are snapshots between requests, not a peak sampled during inference. The Docker script samples container memory every 0.5 s during inference.

### Browser journey: `node tests/e2e/dashboard_journey.mjs` → 35/35 PASS (final run)

The **first run scored 34/35.** It failed "disabled-VLM reason shown on VLM card": the card said *"VLM not invoked: insufficient localised evidence, or generation unavailable."* even though the server had returned *"Experimental VLM is disabled on this server (CPU deployment)…"*. I fixed this in `frontend/src/App.tsx` (the card now shows `vlm_error` when the server provides it) and re-ran: 35/35, twice.

| Check | Result | Detail |
|---|---|---|
| Page loads; heading rendered | PASS | HTTP 200; "AI Image Forensics" |
| Analyse button disabled before upload; VLM toggle off by default | PASS | |
| Preview shown after file selection | PASS | `blob:` URL image; file name shown in the dropzone |
| Loading state | PASS | spinner, "Analysing...", button disabled |
| Rendered result | PASS | "AI-generated", "AI-generated model score: 96.7%", "1 region", "Edge / shape", 7 artifact rows, badge "CV only" |
| Evidence overlay decoded | PASS | 1248×832 `data:image/png` |
| Evidence views: Probability map, Region outlines, Unaltered crop | PASS | each image decoded; scale and caption shown |
| Compare view opens | PASS | |
| Report sections | PASS | CV authenticity prediction · Stage 2 artifact signal · VLM visual observation · Evidence limitations · Evidence reliability |
| VLM card with VLM off | PASS | "Enable experimental observation before analysis…" |
| VLM card with VLM requested (disabled server) | PASS (after fix) | shows the server's "disabled" reason |
| `.txt` rejected client-side | PASS | "Choose a PNG, JPG or WebP image." |
| Error cleared on next file | PASS | |
| Corrupt PNG → server error shown | PASS | "Cannot decode the uploaded image"; button usable again |
| Empty file → server error shown | PASS | "The uploaded image is empty" |
| File over 20 MB rejected client-side | PASS | "Image must be smaller than 20 MB." |
| Uncaught page errors / failed requests | PASS | none |
| HTTP errors | PASS | only the 2 deliberate 400s |
| Console | PASS | only 2 "Failed to load resource: 400" entries, which are Chrome's log of the deliberate invalid uploads |

Screenshots were reviewed visually: the desktop result page, the region outlines and the 390 px mobile layout all render correctly.

### Other native checks

| Check | Result |
|---|---|
| `PYTHONPATH=. .venv/bin/python -m pytest -q` | PASS: 17 passed |
| `npm --prefix frontend run lint` | PASS: no findings |
| `npm --prefix frontend run build` | PASS: `index-DKXVvVDh.js` (new hash after the App.tsx fix), CSS unchanged |

## Docker results — 2026-12-07

Full run: `bash scripts/verify_docker.sh` → evidence in `outputs/api/docker_verify_20261207_152323/` (git-ignored). Container `tracelens-tracelens-1`, image `tracelens:local`.

### What served the tested URL

Before the run I stopped the native uvicorn (PID 52044, working directory = this project) with SIGTERM; its log ends "Application shutdown complete". Port 8502 was confirmed free. During the API and browser checks, the only listener on `127.0.0.1:8502` was `com.docker.backend` (Docker Desktop's port forwarder). The container log recorded exactly 4 `POST /api/analyze` lines during the browser journey, which matches the journey's 4 analyze requests (valid image, VLM requested, corrupt PNG, empty file).

### Build and image

| Item | Value |
|---|---|
| First build (no cache) | Succeeded on the first attempt in 303 s, including `pip check` inside the build. No fixes were needed. |
| Image size | 2,588 MB (2.41 GiB) unpacked. The Python venv layer is 1.81 GB: torch 718 MB, pyarrow 141 MB, scipy 111 MB, cv2 74 MB, pandas 72 MB, sklearn 49 MB, av 27 MB. Checkpoints 44.8 MB, frontend 0.3 MB. |
| Compressed transfer size | 589 MB (`docker save \| gzip -1`, 26 s) |

### Check results

| Check | Result |
|---|---|
| `verify_api.py` (first run) | **31 PASS / 0 FAIL / 0 WARN** |
| Browser journey against the container | **35/35 PASS** (click → rendered result 1.8 s) |
| `docker compose restart` → liveness 8.8 s, ready 0.9 s later → `verify_api.py` again | **31 PASS / 0 FAIL / 0 WARN** (same container ID, new start time) |
| Docker health status | `healthy` (the healthcheck probes `/api/ready`) |
| Container log | No warnings or tracebacks; graceful shutdown on restart; warm-up logged at 0.8 s and 1.0 s |
| `pytest` inside the container | **NOT RUN**: pytest is not in the runtime image. The black-box regression above covers the inference path; `pytest` passed natively (17 passed). |

### Prediction regression vs SageMaker GPU baseline (tolerance 1e-3; see "Baseline and tolerance")

| Image | Field | Baseline (GPU, torch 2.8) | Container (CPU, torch 2.8.0+cpu) | \|Δ\| |
|---|---|---|---|---|
| image_17 | verdict / category / regions | AI-generated / Edge / shape / 1 | identical | — |
| image_17 | ai_probability | 0.9669133 | 0.9669130 | 2.4e-7 |
| image_17 | artifact_score | 0.9620969 | 0.9620970 | 1.2e-7 |
| image_0 | verdict / category / regions | Authentic / Symbol / text / 0 | identical | — |
| image_0 | ai_probability | 0.0783798 | 0.0783797 | 8.9e-8 |
| image_0 | artifact_score | 0.7367661 | 0.7367663 | 1.8e-7 |

The results were identical after the restart.

### Readiness and latency (container, client-side `curl`/urllib timings)

| Measurement | Value |
|---|---|
| Liveness after `up` / after `restart` | 8.0–8.5 s / 8.8 s |
| Warm-up enabled: `/api/ready` before warm-up finishes | 503 `{"state":"warming_up"}` while `/api/health` was already 200 |
| Ready after liveness (warm-up on) | 0.6 s (warm-up inference 0.76 s); 0.9 s after restart (warm-up 0.98 s) |
| Warm-up disabled: `/api/ready` before any request | 503 `{"state":"not_started","cv_loaded":false}` |
| **True cold first request** (warm-up off, includes model load) | **1.96 s**; then 1.58 s and 1.25 s |
| First real request after warm-up | 2.74 s (first run), 1.26 s (after restart) |
| **Warm requests** (5 sequential) | 1.16, 1.12, 1.27, 1.03, 1.05 s (median **1.12 s**); after restart 1.21–1.25 s (median 1.23 s) |
| Limited to 2 CPUs (`docker run --cpus 2`) | warm-up 3.27 s; requests 1.96, 1.76, 1.60, 1.67, 1.93 s |
| Limited to 1 CPU (`--cpus 1`) | warm-up 12.26 s; requests 3.18, 2.37, 3.11, 3.04, 2.43 s |

### Memory (container)

Every figure below is an observation from this run, not a guaranteed peak. "Kernel peak" is the cgroup v2 `memory.peak` high-water mark, which includes reclaimable page cache.

| Scenario | Method | Value |
|---|---|---|
| Idle after warm-up | `docker stats` | 444.5 MiB / 2 GiB limit |
| During `verify_api.py` (sequential requests) | `docker stats`, **measured interval median 2.01 s** (6 samples over 10.1 s) | min 526, median 550, highest sample **560 MiB** |
| Since restart, after warm-up + 31 checks | kernel `memory.peak` | **593 MiB** |
| Idle after a fresh restart | kernel `memory.peak` / `memory.current` / anon | 484 / 436 / 430 MiB |
| **Worst case allowed by the app:** 4 concurrent 5400×3600 (19.4 MP) JPEG uploads (requests are processed one at a time by the model lock; finished at 3.9, 6.7, 8.9, 11.6 s) | `memory.current` + anon sampled **every 0.11 s** inside the container (221 samples) | highest sample **1036 MiB** (anon 1023 MiB) |
| Same worst case | kernel `memory.peak` | **1146 MiB** |

The earlier 2 s `docker stats` interval is longer than one inference (about 1.1 s), so that sampler could easily miss short spikes. That is why the 0.11 s in-container sampler and the kernel high-water mark were added.

### Production stack (deploy/lightsail/compose.yaml) tested locally

Run as a separate Compose project (`tracelens-deploytest`), with Caddy 2.11.9 in plain-HTTP mode on `127.0.0.1:8088`, then torn down with its own volumes. Other containers and volumes were not touched.

| Check | Result |
|---|---|
| App reachable only through Caddy | PASS: the app container exposes `8502/tcp` with no host binding |
| `verify_api.py` through Caddy | **31 PASS / 0 FAIL / 0 WARN** |
| Browser journey through Caddy | **35/35 PASS** |
| Security headers | `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: strict-origin-when-cross-origin`; `Server` header removed |
| 30 MB body | 413 from Caddy (before Python) |
| Compression | `Content-Encoding: gzip` applied, but the analysis response only shrank 3,705,488 → 3,657,241 bytes (1.3%): 2.78 MB of PNG inside base64 |
| `HEAD /` | 405 (FastAPI routes are GET-only; this was already the case and does not affect browsers, but it matters for uptime monitors that use HEAD) |

## Source-control evidence

| Check | Result |
|---|---|
| `.git` in the project or parent folders | None found |
| Remote `srivishnu06/evidence-based-ai-image-forensics` | `main` = `1bd1517`; 3 commits; 264 files; clone 630 MB |
| Remote vs working copy | 262 identical · 2 differ (`.gitignore`, `api_server.py`) · 0 only on GitHub |
| Remote `api_server.py` vs the pre-M1 backup | Byte-identical |
| Working tree after `git init` + mixed reset | Identical size and mtime for every file |
| Secret-pattern scan of the full branch diff (`main..tracelens/dev`: AWS keys, GitHub tokens, private keys, password/secret/token assignments, email addresses) | No matches |
| Checkpoint / research-output changes in the branch | 0 files under `checkpoints/` or `outputs/` |
| Binary or generated files in the branch | None (22 files, about 1.3k lines of text) |
| Repository location | Moved: `srivishnu06/…` → **`srivishnumahendran/evidence-based-ai-image-forensics`** (GitHub redirect notice on push); `origin` updated. Public repository, default branch `main` |
| Push | `git push -u origin tracelens/dev` (normal push, no force), using the existing macOS keychain credential |
| Pull request | **Draft PR #1**: https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/pull/1 (`tracelens/dev` → `main`; draft; not merged) |

---

# Milestone 3: deployment preparation (2026-12-07)

## AWS access

| Check | Result |
|---|---|
| AWS CLI (`aws`, `lightsailctl`) on the admin Mac | **Not installed** |
| `~/.aws` config/credentials; `AWS_*` environment variables | **None** |
| Account, existing Lightsail resources, Sydney bundle verified via API | **NOT RUN**: blocked by the missing authentication (see RUNBOOK §0) |
| Provisioning, deployment, public-URL tests, cloud measurements | **NOT RUN**: same blocker. No AWS resource has been created, and there is no public URL |

## Pricing, tax and currency inputs (public sources, checked 2026-12-07)

| Input | Value | Source |
|---|---|---|
| Lightsail Linux General Purpose $12 bundle | 2 GB RAM, 2 vCPU, 60 GB SSD, 3 TB listed transfer, 20% per-vCPU CPU baseline | aws.amazon.com/lightsail/pricing; Lightsail baseline-CPU docs |
| Sydney transfer | Sydney (with Mumbai, Jakarta, Malaysia, Hong Kong, São Paulo) plans "include half the data transfer allowances", so **1.5 TB** | Lightsail pricing page |
| GST | AWS Australia charges 10% GST to Australian accounts | aws.amazon.com/tax-help/australia |
| USD→AUD | 1.5225 (frankfurter.dev, 2026-12-04); 1.5190 (open.er-api, 2026-12-07) | |
| Estimate | US$12.00 + 10% GST = US$13.20 ≈ **A$20.1/month** (+ ≈A$0.6 if your card charges a ~3% FX fee) | within the A$50 limit |

## Trusted HTTPS on a bare IPv4 address

| Check | Result |
|---|---|
| Let's Encrypt profiles doc | IP identifiers are allowed **only** in `shortlived` (160 h ≈ 6 days); `classic`/`tlsserver` are DNS-only |
| Let's Encrypt production ACME directory (`/directory` meta.profiles) | Lists `classic`, `shortlived`, `tlsserver` |
| Let's Encrypt announcement 2026-01-15 | Six-day and IP-address certificates generally available; "IP address certificates must be short-lived certificates" |
| Caddy docs | The default for IP sites is the **internal (untrusted) CA**, so the issuer must be set explicitly. The `acme` issuer supports `profile` (experimental). Release notes: IP certificates (2.8.0), ACME profiles (2.10.0) |
| Production Caddyfile, `caddy validate` + `caddy adapt` with Caddy 2.11.9 | Valid. The IP subject's **only** issuer is `acme`, `ca=https://acme-v02.api.letsencrypt.org/directory`, `profile=shortlived`; `default_sni` set; HTTP/1.1 and HTTP/2; timeouts set |

### Empirical test: Caddy 2.11.9 against Pebble 2.10.3 (Let's Encrypt's ACME test server)

**What this proves and doesn't prove:** it checks the ACME *mechanics* of the pinned Caddy (IP identifier, profile, challenge, storage, renewal, SNI handling). Pebble is a test CA, so this does **not** show public trust. That can only be shown on the real deployment.

| Test | Result |
|---|---|
| Issue a certificate for IP `172.30.0.10` with `issuer acme { profile shortlived }` | PASS: TLS-ALPN-01 solved; SAN = `IP Address:172.30.0.10`; validity = the configured 240 s; curl strict verification against Pebble's root: `ssl_verify_result=0`, HTTP 200 |
| Restart Caddy (persistent `/data` volume) | PASS: "reloading managed certificate" from storage. It was inside its renewal window, so Caddy renewed via ARI and hot-swapped it; verification still 0 |
| Automatic renewal **without restart** (`renew_interval 20s`, 240 s certificates) | PASS: Caddy log shows renewals at 04:45:17 and 04:47:37 ("certificate renewed successfully" → "replaced certificate in cache"). Watcher: served serial changed 6F37…→B507… (04:50:06) → 40FE… (04:52:28), each before expiry; `verify=0 http=200` on all 12 probes over 3 min |
| Production topology: client connects to a **different** (private) address than the certificate's IP, **without SNI** (like browsers behind Lightsail NAT + Docker forwarding) | **Without `default_sni`: FAIL** (`tlsv1 alert internal error`, HTTP 000). **With `default_sni`: PASS** (HTTP 200, verify 0). `default_sni` was added to the production Caddyfile |
| Note | My first renewal watcher produced no data (`docker` was missing from its PATH). I fixed it and re-ran it; the results above come from the re-run plus Caddy's own log |

**Certbot** was not needed, because the pinned Caddy obtains and renews IP certificates natively.

## Public-demo guards (added in commit 612023b)

| Test (native uvicorn, Mac) | Result |
|---|---|
| 6 concurrent 19.4 MP uploads, `TRACELENS_MAX_PENDING_ANALYSES=2` | 4 × **429** in 27–32 ms ("server is busy…"); 2 × 200 (5.1 s, 9.5 s) |
| `/api/ready` during those decodes (decoding now off the event loop) | 200 in 1.5–10 ms |
| `TRACELENS_RATE_LIMIT_PER_MINUTE=3`, 4 sequential requests | 200, 200, 200, then **429** with `Retry-After: 60` |
| Server log | 0 tracebacks |

## Re-verification of the rebuilt image (commit 612023b)

Image `sha256:0d9f5772068ea4de5c20dff8401f0d1fbec0dac72029acd7b83e89c25ed28a81` (2,587,978,712 bytes), built from commit `612023b`.

| Check (`scripts/verify_docker.sh`) | Result |
|---|---|
| Cold start (warm-up off): `/api/ready` 503 `not_started` → first request | 1.51 s, then 1.27 s and 1.14 s |
| Normal start: liveness 7.9 s, ready 0.6 s later; Docker health | `healthy` |
| `verify_api.py` | **31/31**; warm median 1.12 s |
| Browser journey (served by the container: `com.docker.backend` on :8502; 4 POSTs in the container log) | **35/35** |
| Restart → liveness 8.2 s, ready 0.7 s later → `verify_api.py` | **31/31**; warm median 1.10 s |
| Memory: idle / highest `docker stats` sample (2.00 s interval) | 446 MiB / 556 MiB |

## Production-file rehearsal (unchanged `deploy/lightsail/compose.yaml` + `Caddyfile`)

Only these substitutions, through a scratch override file: CA = Pebble (`TRACELENS_ACME_CA`, trusted via `SSL_CERT_FILE`); "public IP" = a Compose-network address; host ports 127.0.0.1:8088/8443.

| Check | Result |
|---|---|
| Caddy obtained the IP certificate via the configured ACME directory | PASS |
| Mac → Docker port forwarding → Caddy, **no SNI**, strict verification against the issuing root | PASS (HTTP 200, verify 0) |
| `http://` → `308 https://<ip>/` | PASS |
| `verify_api.py` through Caddy (container client, strict TLS) | **31/31**; warm median 1.08 s |
| 4 concurrent 19.4 MP uploads | 2 × 429 (≤ 85 ms), 2 × 200 (3.2 s, 5.7 s) |
| 21 rapid requests from one client (20/min limit) | 20 × 415, then **429** |
| Another client during that window | 415 (not limited), so the limit is keyed on the real client IP via `X-Forwarded-For` |
| Rehearsal torn down (its project, volumes and tag only) | Done; other containers untouched |

---

# Milestone 4: v1.1 release and public deployment (2026-12-07)

## Local verification of the release image (`scripts/verify_docker.sh`, evidence `outputs/api/docker_verify_20261207_171518`)

| Check | Result |
|---|---|
| Source revision / image | `28a5744b7923769333af5de91dc892be68b4382d` → `sha256:4eb2b214572d1c27563069b182f121b8cabf900b6b217852c9744d95f3485fde`, 1.70 GiB (M3 image: 2.41 GiB); OCI revision label matches |
| Cold start (warm-up off) | `/api/ready` 503 `not_started`; first request 2.31 s, then 1.32 s, 1.10 s |
| Normal start | liveness 5.0 s, ready 1.2 s later (warm-up 1.51 s); Docker health `healthy`; idle 341 MiB |
| `verify_api.py` (before / after restart) | **31/31** / **31/31**; warm median 1.34 s / 1.09 s; max prediction drift vs baseline 2.4e-7 |
| Memory during API checks | highest 2 s sample 451 MiB (a sample, not a guaranteed peak) |
| Import hygiene inside the container | torch 2.8.0+cpu, CUDA build None; datasets, pyarrow, scikit-learn, qwen-vl-utils neither imported nor installed |
| Browser journey (`dashboard_journey.mjs`, incl. axe-core 4.14.1 WCAG 2.1 AA in light and dark) | **51/51** |
| Request behaviour (`request_behaviour.mjs`: stale response replaced, stop waiting, 120 s timeout on a fake clock, 429, network failure) | **11/11** |
| Release archive | `tracelens-28a5744b7923.tar.gz`, 421,017,886 bytes, SHA-256 `55e524801a140e70086cd08420301b7b53a53b7599590f7e490eda807747ad0c` |

Other checks on the same commit: `pytest` **36 passed** (20 in `tests/test_server.py`, including an inference regression against the baseline); `ruff` and `eslint` clean; watchdog scenarios **14/14** (`tests/deploy/test_healthwatch.sh` in a Linux container, after the race fix below).

### Before/after UI evidence

- The stale-response bug in the old UI was reproduced: image_0 selected while image_17's "AI-generated" result was shown (`docs/screenshots/before/stale-response-bug.png`). The new UI discards responses whose request id is no longer current (`docs/screenshots/after/stale-response-fixed.png`; covered by `request_behaviour.mjs`).
- axe-core found 20 light-theme contrast failures (4.12–4.42:1) in the first v1.1 build. The tokens were darkened and the image rebuilt: **0 violations** in light and dark, at 1440 px and 390 px.
- Lighthouse (lab, empty page, local container without compression): desktop 100/100/100/100 (FCP 0.5 s, LCP 0.5 s, CLS 0); mobile performance 95 and 100 for the rest (FCP 2.3 s, LCP 2.5 s, TBT 20 ms); 274 KiB transferred. These are lab figures, not field data.

## AWS (account masked ****8125; `aws login` temporary credentials as the root user; no access keys created)

| Step | Result |
|---|---|
| Inventory before creation | No Lightsail instances, static IPs, key pairs, disks or snapshots in any enabled region |
| Bundle check via API | `small_3_2`: US$12, 2 vCPU, 2 GB, 60 GB, `transferPerMonthInGb` 1536 in ap-southeast-2 |
| Created | `tracelens-1` (`i-0dc63fb2cc7543084`, Ubuntu 24.04, ap-southeast-2a, 2026-12-07 17:15 AEDT); static IP `tracelens-ip` 16.178.65.23; key pair `tracelens-admin`; firewall 80/443 public, 22 admin IP/32 + `lightsail-connect` |
| Launch script | First run failed (`set: Illegal option -o pipefail`: Lightsail runs launch scripts with `/bin/sh`). Fixed in `setup-instance.sh` (re-exec under bash) and run once over SSH: Docker 29, Compose v5.8.1, 2 GiB swap |
| Ship | `ship-image.sh`: archive checksum verified on both ends; remote image ID equals the verified ID; ~2 min 22 s |
| Certificate | Let's Encrypt production, issuer YE1, SAN `IP Address:16.178.65.23`, valid 2026-12-07 05:21:52 → 2026-12-13 21:21:51 UTC (160 h), serial `06601630686A70D9FBF5128A3911EC92A5EF` |

## Public verification (`bash tests/e2e/verify_public.sh 16.178.65.23` → ALL PASSED; evidence `outputs/api/public_verify_20261207_172046`)

No check disabled certificate verification.

| Check | Result |
|---|---|
| macOS curl with the system trust store | PASS |
| Python with certifi roots and strict IP-SAN matching | PASS |
| `http://16.178.65.23/` | 308 → `https://16.178.65.23/` |
| Response headers | CSP (with the theme-script hash), `nosniff`, `X-Frame-Options: DENY`, Referrer-Policy, Permissions-Policy, compression; HTTP/2 |
| Port 8502 from the internet | Not reachable |
| `verify_api.py https://16.178.65.23` (before / after restart) | **31/31** / **31/31**; first analysis 2.28 s / 2.17 s; warm 1.88–2.94 s (median 2.34 s) / 1.77–2.24 s (median 1.98 s); max prediction drift 4.2e-7 |
| Browser journey in Google Chrome against the public URL | **51/51**, including axe light and dark |
| Request behaviour against the public URL | **11/11** |
| 4 concurrent ~19 MP uploads (in-flight cap 2) | 2 × 429 (2.6 s), 2 × 200 (6.85 s, 9.09 s) |
| 21 rapid requests from one client (20/min) | 20 × 415, then 429 |
| `docker compose restart` | public `/api/ready` 200 again after 9 s; **same certificate serial** (loaded from `caddy_data`, not re-issued); `verify_api` 31/31 afterwards |
| Running image on the server | `sha256:4eb2b214…5fde` |

### Server measurements (`docker stats`, cgroup `memory.peak`, `free`, during the run)

| Moment | App memory | cgroup peak | Host available | Swap used | Load (1 min) |
|---|---|---|---|---|---|
| After API checks | 427.5 MiB | 562 MiB | 1,023 MiB | 0 | 0.37 |
| After the 4 concurrent large uploads | 642.6 MiB | 969 MiB | 820 MiB | 0 | 0.18 |
| End of run (after restart) | 381.4 MiB | 508 MiB | 1,007 MiB | 0 | 0.54 |

### Lightsail instance metrics (`get-instance-metric-data`, 5-minute buckets, AEDT)

| Bucket | CPUUtilization avg / max | BurstCapacityPercentage | BurstCapacityTime |
|---|---|---|---|
| 17:15 | 13.9 % / 41.8 % | — | — |
| 17:20 | 12.8 % / 37.9 % | 0 % | 0 s |
| 17:25 | 5.3 % / 18.7 % | 0.19 % | 33 s |

The new instance had no burst credit during the tests, so these latencies reflect roughly baseline CPU. They are single-request measurements; sustained throughput was **not** measured and is not extrapolated from the Mac.

### Watchdog race found during the run, and the fix

During the deliberate `docker compose restart`, the 5-minute cron watchdog ran while the containers were being recreated, saw them missing, and logged `RECOVER restarting caddy (proxy container missing)` (2 restarts recorded in the 6 h budget). It did not cause an outage beyond the manual restart itself, and the next run logged `OK … cert_hours_left=158`. Fix (not an image input; installed on the instance): a container must still be down after a 60 s re-check before it is restarted, and a `.maintenance` flag pauses restarts; `ship-image.sh` and `verify_public.sh` set the flag around their own Compose operations. Two scenario tests were added (14/14 pass).


## Release closeout checks (2026-12-07 06:50 UTC, from the admin Mac)

| Check | Result |
|---|---|
| `curl -v https://16.178.65.23/api/ready` (macOS system trust) | `subjectAltName: host "16.178.65.23" matched cert's IP address`; issuer `C=US; O=Let's Encrypt; CN=YE1`; expire date `Dec 13 21:21:51 2026 GMT`; HTTP 200, `ssl_verify_result` 0 |
| Python `ssl.create_default_context(cafile=certifi.where())` (CERT_REQUIRED + IP match) | TLS 1.3; SAN `IP Address:16.178.65.23`; notBefore Dec 7 05:21:52, notAfter Dec 13 21:21:51 2026 GMT; serial `06601630686A70D9FBF5128A3911EC92A5EF` |
| `/api/health` | 200: `status ok`, `version 1.1.0`, `device cpu`, `readiness ready`, limits 20 MB / 20 MP / 2 pending / 20 per min |
| `/api/ready` | 200: `ready true` |
| Caddy certificate metadata (ARI) | Suggested window 2026-12-10 12:15:42–15:26:31 UTC; selected 2026-12-10 14:03:03 UTC. **Production renewal not yet observed** |
| Alert delivery | Watchdog output goes to the journal only; no `sendmail`/`msmtp` on the host, and no Lightsail alarms or contact methods exist. **No person is notified** |
| IAM | No IAM users before this step, only service-linked roles, no Identity Center, no Organization, root MFA **not** enabled, no access keys. Created `tracelens-operator` (no password, no keys) + `TraceLensLightsailOperator`. Access Analyzer `validate-policy`: no findings. Policy simulator: Sydney deploy/operate/teardown actions and `aws login` sign-in actions allowed; IAM, EC2, ECR, RDS, Lightsail DB/LB/bucket/snapshot, `GetInstanceAccessDetails` and writes in us-east-1 implicitly denied. **Sign-in validation as the operator: NOT RUN** (needs the owner to enable console access and MFA) |

## Closeout follow-up (2026-12-08, all AWS calls with `--profile tracelens-operator`, region ap-southeast-2)

The admin's home IP addresses are shown as `<previous-admin-ip>` and `<admin-ip>` (redacted 2026-12-10; earlier Git history still contains them).

| Check | Result |
|---|---|
| Owner's real run of `deploy/lightsail/iam/validate-operator.sh` | **9 passed, 0 failed; operator identity OK** (reported by the owner) |
| `aws sts get-caller-identity` | `arn:aws:iam::****8125:user/tracelens-operator` |
| Firewall before | 80, 443: `0.0.0.0/0` + `::/0`; 22: `<previous-admin-ip>/32` + `lightsail-connect` |
| Admin Mac public IPv4 (checkip.amazonaws.com) | `<admin-ip>`; SSH had been timing out since the home IP changed |
| `put-instance-public-ports` (operator identity) | Succeeded. After: 80, 443 unchanged; 22: `<admin-ip>/32` + `lightsail-connect` only. `/api/ready` stayed 200 |
| Public HTTPS, 05:25 UTC, macOS curl system trust | HTTP/2 200; SAN matched `16.178.65.23`; issuer YE1; expire date `Dec 13 21:21:51 2026 GMT` (135.8 h left); `/api/health` ok, v1.1.0, ready |
| Containers / watchdog | `caddy` and `tracelens` up 23 h (healthy), not restarted; watchdog `OK … cert_hours_left=135 restarts_6h=0/3`. Only non-OK lines in 24 h: the 3 known race lines at 2026-12-07 06:20 UTC. No `.maintenance` flag; `caddy_data` volume present |
| Production renewal | **Not yet observed** (expected). Caddy refreshes ARI regularly: window 2026-12-10 12:15:42–15:26:31 UTC; latest selected time 2026-12-10 14:01:43 UTC (Caddy re-randomises it inside the window) |
| Watchdog with heartbeat (`healthwatch.sh` copied to the instance; previous copy kept as `healthwatch.sh.before-heartbeat`) | Ran once by hand: `OK`, exit 0; no heartbeat URL configured yet, so nothing was sent. No restart |
| `tests/deploy/test_healthwatch.sh` (Linux container) | **18/18** (4 new heartbeat scenarios: none configured, OK ping, `/fail` when under 48 h, `/fail` on TLS failure with no restart) |
| shellcheck (`healthwatch.sh`, `validate-operator.sh`), actionlint (all workflows) | clean |
| External probe script from `uptime.yml`, run in a Linux container | Threshold 48 h: pass (`SAN=IP Address:16.178.65.23 issuer=Let's Encrypt/YE1 hours_left=135.8`). Threshold 200 h: fails as intended |
| Free monitoring tiers | UptimeRobot free: no certificate checks or expiry alerts. Better Stack docs: "Certificate expiration alerts require a paid plan". Healthchecks.io Hobbyist: $0, 20 checks |

## Heartbeat alerting activation (2026-12-09)

The ping URL was entered by the owner at a hidden prompt (`heartbeat.sh set` over `ssh -t`), so it was never shown in this record, the conversation, Git or the PR.

| Check | Result |
|---|---|
| Healthchecks.io check (created by the owner) | period 5 min, grace 10 min, email notifications |
| `/opt/tracelens/.env` after `heartbeat.sh set` | mode 600, `ubuntu:ubuntu`, 12 lines; keys `TRACELENS_ACME_CA`, `TRACELENS_HEARTBEAT_URL`, `TRACELENS_HTTPS_BIND`, `TRACELENS_HTTP_BIND`, `TRACELENS_SITE_ADDRESS`, `TRACELENS_TAG` (all earlier settings kept) |
| Restart needed? | No: Compose doesn't pass `.env` to the containers, and the watchdog reads it each run. Containers stayed up (43 h) |
| Real success ping (manual watchdog run, 01:26:55 UTC) | accepted (HTTP 2xx); journal `HEARTBEAT sent success signal` |
| URL exposure on the instance | 0 occurrences in the 24 h journal, syslog and `~/.bash_history`; curl receives it on stdin, not argv |
| Deliberate failure (`heartbeat.sh test-fail`, 01:27:02 UTC = 12:27 AEDT) | accepted (HTTP 2xx); website `/api/ready` 200 throughout |
| Failure email | **Received by the owner at 12:27 AEDT; dashboard showed the check down (owner-confirmed)** |
| Recovery | Scheduled watchdog run 01:30:02 UTC `OK`; `HEARTBEAT sent success signal` 01:30:03 UTC; public `/api/ready` 200 with normal validation from the Mac |
| Code | URL on stdin and kept out of logs; `heartbeat.sh` helper; watchdog scenarios 18/18 (including "URL not in argv or log"); shellcheck clean. Helper tested in a container with a fake URL (other settings kept, mode 600, bad input refused, no TTY refused, no echo when pasted at the prompt) |
| External GitHub probe (`uptime.yml`) | **Pending**: runs only from `main`; not activated or tested |

# Release candidate v1.1 + wording corrections (2026-12-10, local only, not deployed)

Changes: result wording in the UI, generated report and downloaded `.txt` report (commits `450b5af`, `9733481`). Labels "Flagged as AI-generated" / "Not flagged as AI-generated" for the same rule (`ai_probability ≥ auth_threshold`); "AI-generated model score", "Category score", "Score map"; statements that scores are not calibrated probabilities, that a negative result doesn't establish authenticity, and that Stage 2 outputs don't explain Stage 1; detector sensitivity findings scoped to the evaluated data; footer link to `ATTRIBUTION.md`. Numbers, thresholds, API field names, checkpoints and model logic unchanged.

| Check | Result |
|---|---|
| `pytest -q` (native, real checkpoints) | 142 passed (includes new `tests/test_report_wording.py`, and the CPU regression against the saved GPU baseline with legacy labels mapped) |
| CI lint: `ruff check` / `ruff format --check` on `server api_server.py tests/test_server.py` | passed. A pre-existing import-order finding in `src/inference/evidence_quality.py` (outside CI's lint scope) was left as is |
| Frontend `npm run lint`, `npm run build` (`tsc -b` + Vite) | passed |
| `scripts/verify_docker.sh`, candidate `97334810d4ec` (evidence `outputs/api/docker_verify_20261210_135255`, git-ignored) | build OK; cold start: first request 200 in 1.10 s; warm start: liveness 3.6 s, ready 0.3 s later, Docker `healthy`; idle memory 340 MiB, highest sample during API checks 457 MiB of 2 GiB; API checks 31/31; CPU-only import hygiene passed; browser journey 54/54 (including axe WCAG 2.1 AA light and dark: 0 violations; "Score map" view; report wording; attribution link); request behaviour 11/11; **restart recovery**: liveness 3.7 s, ready 0.6 s later, API checks 31/31 after restart |
| Supplementary layout check (Playwright + local Chrome, same setup as the e2e tests; script and screenshots kept outside Git because they show dataset images) | 21/21: light 390 px (not-flagged result), dark 390 px (flagged result), dark 1440 px; verdict labels, no clipped changed text, no horizontal overflow, score-map legend wording, attribution link visible. Screenshots reviewed by eye |
| Defects found and fixed during verification | (1) the hero text and page description still said the app shows "the visual evidence behind that estimate", presenting Stage 2 as an explanation of Stage 1: reworded (`9733481`); (2) the new second Prediction paragraph had no spacing: one CSS rule added |
| Earlier candidate `450b5af0dcd0` | also passed the full procedure (evidence `outputs/api/docker_verify_20261210_134953`); superseded by `97334810d4ec` because of the two fixes above |
| Production and rollback | Untouched. Public `/api/health` 200 (`version 1.1.0`) and `/api/ready` 200 on 2026-12-10; deployed image `tracelens:28a5744b7923` (`sha256:4eb2b214…`) still tagged locally; its archive `tracelens-28a5744b7923.tar.gz` passes `shasum -c` |

**Candidate (not deployed):** source `97334810d4ec065473439b6195d3ad6e90aff057`; image `tracelens:97334810d4ec`, ID `sha256:a3a6f68db4c9bc6e57aaebafeda996c4e9d9bfc529fc91eedd6fd10fe0bc4ac8`, label `org.opencontainers.image.revision` = that commit; archive `outputs/api/release/tracelens-97334810d4ec.tar.gz` (git-ignored), 421,025,713 bytes, SHA-256 `91701eba90be80aa47afdccec5010ef39ce20753bbbd2c9c381bead39e718ac9`. Later documentation-only commits don't change any image input.

# Deployment of release 97334810d4ec (2026-12-10, AWS calls with `--profile tracelens-operator`, ap-southeast-2)

| Step | Result |
|---|---|
| Identity and target | `arn:aws:iam::****8125:user/tracelens-operator`; instance `tracelens-1` running in `ap-southeast-2a` (`small_3_2`); static IP `tracelens-ip` = `16.178.65.23`, attached to `tracelens-1` |
| SSH access | Port 22 had timed out (the admin's home IP had changed). `put-instance-public-ports` restated the existing rules: 80 and 443 unchanged (`0.0.0.0/0` + `::/0`); port 22 source replaced with the admin's current IPv4 /32 (not recorded here) plus `lightsail-connect`. SSH then worked |
| Before deploying | Running `tracelens:28a5744b7923` (ID `sha256:4eb2b214…`, healthy, up 2 days) and `caddy:2.11.9-alpine` (started 2026-12-07 06:26:41 UTC). `/opt/tracelens/{compose.yaml,Caddyfile,env.example,healthwatch.sh,heartbeat.sh}` byte-identical (SHA-256) to the repository, so `ship-image.sh` replaced no server-specific file. `.env` mode 600 with its 5 settings (values not shown); heartbeat configured. Disk 13 % used (51 GB free). Watchdog `OK` and heartbeat accepted at 03:25 and 03:30 UTC |
| Build identity | Image built and verified from `97334810d4ec…`; merged `main` `a9cbe50…` has identical image inputs (`git diff` empty) and was not used to rebuild. Local image ID and revision label, and the archive SHA-256 `91701eba…`, matched the release record |
| Deploy | `RELEASE=97334810d4ec bash deploy/lightsail/ship-image.sh 16.178.65.23` from `main`: archive checksum OK on both ends; remote image ID `sha256:a3a6f68db4c9bc6e57aaebafeda996c4e9d9bfc529fc91eedd6fd10fe0bc4ac8` equals the verified ID; `releases.log` `28a5744b7923 -> 97334810d4ec`; app container recreated 03:34:05 UTC and healthy; **Caddy not restarted** (still started 2026-12-07 06:26:41 UTC); `.maintenance` removed; `.env` keeps its 5 settings, only `TRACELENS_TAG` changed |
| Running identity | `tracelens:97334810d4ec`, ID `sha256:a3a6f68d…`, label `org.opencontainers.image.revision` = `97334810d4ec065473439b6195d3ad6e90aff057`; checkpoints inside the container `deit_tiny_detector.pt` `40a30bf1…`, `deit_region_calibrated.pt` `e34135ce…` (unchanged) |
| Public HTTPS (normal validation) | issuer Let's Encrypt `YE1`, IP SAN matched, `SSL certificate verify ok`; HTTP → 308 to HTTPS; port 8502 closed; `/api/health` `ok`, version 1.1.0, cpu, ready, VLM off; `/api/ready` 200 |
| Served frontend | bundle `index-yf9vOPvK.js` (the candidate's; previous release served `index-IOMjQPCz.js`); page text "from a separate model, shows candidate visual evidence"; bundle contains "Score map", "selected on a small validation set", "Dataset and model attribution" and the `blob/main/ATTRIBUTION.md` link, and no "Probability map" or "calibrated threshold" |
| API smoke (`tests/e2e/verify_api.py https://16.178.65.23`, certifi trust as in `verify_public.sh`) | 31/31 passed; verdicts "Flagged as AI-generated" (image_17) and "Not flagged as AI-generated" (image_0), matching the baseline rule; scores within tolerance |
| Browser smoke (`tests/e2e/dashboard_journey.mjs`, Chrome, normal validation) | 54/54 passed: upload and inference, evidence overlay and "Score map"/region-outline views, region count, report wording, `.txt` report download, attribution link, axe WCAG 2.1 AA light and dark 0 violations, mobile layout |
| Thresholds served | `auth_threshold` 0.5141081809997559; category thresholds `[0.53, 0.16, 0.53, 0.82, 0.13, 0.57, 0.2]`; localisation 0.14 (unchanged) |
| Attribution link | `https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/blob/main/ATTRIBUTION.md` → 200 |
| Watchdog after deploy | 03:35:01 UTC `OK app=running/healthy edge=ok cert_hours_left=89 restarts_6h=0/3 disk=13%`; 03:35:02 UTC `HEARTBEAT sent success signal` (logged only when `curl -f` gets a 2xx, i.e. accepted) |
| Load | Bounded smoke checks only: `verify_api.py` (2 image analyses plus its invalid-input checks), the browser journey (one valid and one deliberately corrupt upload) and one threshold-check analysis. No restart, rate-limit or stress test, no deliberate outage |
| Rollback | Not needed. `tracelens:28a5744b7923` remains loaded on the instance; its archive is on the Mac (`shasum -c` OK) |

**Certificate (read-only, 2026-12-10 03:21–03:36 UTC):** still the original certificate: serial `06601630686A70D9FBF5128A3911EC92A5EF`, valid 2026-12-07 05:21:52 → **2026-12-13 21:21:51 UTC**, 89 h left. The Caddy log since deployment of the proxy has only `got renewal info` / `updated and stored ACME renewal information` entries, and no errors. ARI window **2026-12-10 12:15:42–15:26:31 UTC**; Caddy re-selects a time on each refresh (latest log, 03:16 UTC: 14:04:38 UTC; stored certificate metadata: 14:03:03 UTC). **Automatic renewal is not yet observed**; the 11 December check stays pending. Caddy was not restarted and no issuance was forced.

**External uptime workflow:** active on `main` since the merge (03:13 UTC); no scheduled run yet at 03:36 UTC.

## External uptime workflow: manual runs (2026-12-10)

`.github/workflows/uptime.yml` on `main` (`a9cbe50`), started manually by the owner (`workflow_dispatch`). Outcomes read from the GitHub Actions API:

| Run | Started (UTC) | Input | Result | Steps |
|---|---|---|---|---|
| [48466766638](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/48466766638) | 03:45:20 | normal | ✅ success | readiness over HTTPS (normal validation) passed; certificate issuer / IP SAN / hours-left check passed; simulated failure skipped |
| [48466902533](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/48466902533) | 03:46:23 | `simulate_failure` | ❌ failure (deliberate) | readiness and certificate checks passed; **only** "Simulated failure (notification test)" failed ("Process completed with exit code 1.") |
| [48467019411](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/48467019411) | 03:47:20 | normal | ✅ success | as the first run |

- **Manual runs:** the probe works from GitHub's runners, and a failing run is reported as failed.
- **Failure-notification email:** **received (owner-confirmed, 2026-12-10)** for the deliberate failure run 48466902533. This covers a manually started run, so the email went to the person who started it. Delivery for a failed *scheduled* run hasn't been observed.
- **Scheduled runs:** **none yet** at 03:48 UTC, 35 minutes after the workflow reached `main` (hourly cron at :17). Scheduled-run success is recorded separately once a `schedule` run has completed.
- **Certificate (read-only, 03:48 UTC):** unchanged. Serial `06601630…`, expiry 2026-12-13 21:21:51 UTC; renewal still pending.

# Closeout checks (2026-12-10, read-only)

Nothing was restarted, redeployed or forced. Summary: [COMPLETION_RECORD.md](COMPLETION_RECORD.md).

| Check | Result |
|---|---|
| `main` | `92f95f06d6af` (PR #2 squash, merged 04:02:18 UTC); CI run 48468907409 passed (frontend, backend, deployment scripts, container) |
| Branch preservation | Content comparison, not ancestry. `tracelens/dev` tip `033804b` (PR #1 head) has files identical to `a9cbe50`. `tracelens/deploy-97334810d4ec` tip `8e69ff1` (PR #2 head) has files identical to `92f95f0`. Both branches were then deleted locally and on GitHub |
| Readiness (04:09 UTC) | `https://16.178.65.23/api/ready` → `ready:true`; `/` 200; normal TLS validation |
| Running identity | `tracelens:97334810d4ec`, image `sha256:a3a6f68d…4ac8`, healthy, started 03:34:05 UTC, 0 restarts. Caddy started 2026-12-07 06:26:41 UTC, 0 restarts |
| Watchdog | 04:00 and 04:05 UTC: `OK … cert_hours_left=89 restarts_6h=0/3`, each followed by "HEARTBEAT sent success signal" |
| Rollback | `tracelens:28a5744b7923` (`4eb2b214572d`) still loaded on the instance. On the Mac, archives `tracelens-97334810d4ec.tar.gz` and `tracelens-28a5744b7923.tar.gz` pass `shasum -c` |
| Checkpoints | SHA-256 `40a30bf1…8127` (Stage 1) and `e34135ce…c5fc` (Stage 2), unchanged |
| Uptime workflow, **scheduled** | **No run with event `schedule` yet** (checked once at 04:08 UTC, then every 2 minutes from 04:09 to 05:05 UTC, last at 05:05:41 UTC). This spans the 04:17 UTC cron slot. The workflow is `active` at `.github/workflows/uptime.yml` on the default branch `main` (since 03:13 UTC), the repository is public and not archived, and the same file ran manually three times. GitHub can delay or skip scheduled runs, especially soon after a workflow is added; no configuration defect was found, so nothing was changed. The manual runs (above) do not prove scheduling |
| Certificate (04:03 and 05:05 UTC) | Still serial `06601630686A70D9FBF5128A3911EC92A5EF`, expiry 2026-12-13 21:21:51 UTC. Caddy log: renewal info fetched 03:16:42 UTC; window 12:15:42–15:26:31 UTC; selected 14:04:38 UTC (11 Dec 01:04 AEDT); next recheck after 10:14:44 UTC; no errors. **Production renewal not yet due, so not observed** |

# Final closeout checks (2026-12-16, read-only)

Nothing was restarted, redeployed or forced. The only change was to the firewall: the existing admin SSH rule was updated to the admin's current IPv4 /32 with `provision.sh --apply`, after its plan showed that was the only change. Ports 80/443 (IPv4 and IPv6) and Lightsail browser SSH are unchanged, and SSH is not open to everyone. Summary: [COMPLETION_RECORD.md](COMPLETION_RECORD.md).

**Scheduled uptime runs (`uptime.yml`, event `schedule`; manual runs excluded):** 9 runs, all `success`, all on `92f95f0`.

| Run | Started (UTC) |
|---|---|
| [48613994908](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/48613994908) | 2026-12-10 18:15:18 |
| [48752495513](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/48752495513) | 2026-12-11 09:16:16 |
| [48919876602](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/48919876602) | 2026-12-12 02:33:17 |
| [49008083274](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/49008083274) | 2026-12-12 18:08:37 |
| [49082424292](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/49082424292) | 2026-12-13 07:33:36 |
| [49180744098](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/49180744098) | 2026-12-13 23:46:22 |
| [49303388361](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/49303388361) | 2026-12-14 13:59:55 |
| [49529110547](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/49529110547) | 2026-12-15 11:25:50 |
| [49730488709](https://github.com/srivishnumahendran/evidence-based-ai-image-forensics/actions/runs/49730488709) | 2026-12-16 05:56:12 |

The cron requests an hourly run, about 150 in this period. GitHub ran 9, between 6 and 16 hours apart. Scheduled execution is verified, but **this is not dependable hourly monitoring**. The server watchdog and Healthchecks.io heartbeat (below) are a separate, on-host layer and remain the primary alert path.

**Certificate renewal (Caddy container log, read over SSH):**
- The log starts with the container on 2026-12-07 and includes the rotated file, so every Caddy event since the first issuance is present.
- Caddy (`caddy:2.11.9-alpine`) has run since 2026-12-07 06:26:41 UTC, with 0 restarts.

| Event (UTC) | Log evidence |
|---|---|
| 2026-12-07 06:20:26 | First certificate obtained: serial `06601630686A70D9FBF5128A3911EC92A5EF`, valid to 2026-12-13 21:21:51 |
| 2026-12-10 13:56:41 | "certificate needs renewal based on ARI window" (window 12:15:42–15:26:31, selected 14:03:03); "attempting certificate renewal" with 79.4 h remaining |
| 2026-12-10 13:56:49 | "certificate renewed successfully", serial `059887653EDA0A778B098F215B8F3CE8E988`; "replaced certificate in cache", new expiry 2026-12-17 04:58:13 |
| 2026-12-13 22:36:41 | ARI window reached again (window 19:52:05–23:02:54, selected 22:36:52); "attempting certificate renewal" with 78.4 h remaining |
| 2026-12-13 22:36:46 | "certificate renewed successfully", serial `05BD4589FD72796BAC19CB7586D8112ED0EA`; "replaced certificate in cache", new expiry 2026-12-20 13:38:13 |

- Apart from the 2026-12-07 setup and restart test, the log has no ACME, renewal, TLS or other error or warning entries.
- Each renewal happened while the certificate being replaced still had more than 78 hours left, so the certificates' validity periods overlap.
- The current certificate's start date (2026-12-13 21:38:14 UTC) comes from Let's Encrypt backdating. It doesn't mean the site lacked a valid certificate: Renewal 1 was being served at that time.

**Certificates now (2026-12-16):**

| Source | Serial | Details |
|---|---|---|
| Stored by Caddy | `05BD4589FD72796BAC19CB7586D8112ED0EA` | Let's Encrypt YE2, valid 2026-12-13 21:38:14 → 2026-12-20 13:38:13 UTC |
| Served publicly (06:02 and 06:18 UTC) | `05BD4589FD72796BAC19CB7586D8112ED0EA` | curl "SSL certificate verify ok", SAN matches `16.178.65.23`, expiry 2026-12-20 13:38:13 GMT; openssl `Verify return code: 0 (ok)` |

**Health and identity (2026-12-16):**
- **`/api/ready`:** 200 `{"ready":true,"state":"ready",…}`; `/` returns HTTP/2 200.
- **Running services:**
  - `tracelens:97334810d4ec` (`sha256:a3a6f68d…4ac8`), healthy, started 2026-12-10 03:34:05 UTC, 0 restarts.
  - Caddy: 0 restarts.
- **Rollback image:** `tracelens:28a5744b7923` (`4eb2b214572d`) still loaded.
- **Watchdog journal (on-host, 2026-12-10 00:00 → 2026-12-16 06:15 UTC):**
  - 1,804 runs, all `OK`, with 1,804 "HEARTBEAT sent success signal". That is one run every 5 minutes, none missing.
  - No `WARN`, `FAIL` or `RECOVER` entries.
  - Lowest `cert_hours_left` was 78 (2026-12-13 22:00–22:10 UTC, just before Renewal 2).

**Evidence limits:**
- Verified:
  - automatic renewal (twice);
  - unbroken certificate validity;
  - every 5-minute on-host HTTPS check passing, with full certificate validation through the local Caddy.
- Not established: public HTTPS availability *between* checks. The external probe sampled it 9 times, and nothing outside AWS checks every few minutes.
- Not retained: Renewal 1's start date and intermediate. Only its serial and expiry are in the log.

## Move to /tracelens/ (2026-12-21)

TraceLens moved from `/` to `/tracelens/`, so that the server can host several apps. Only the proxy, Compose and monitoring configuration changed. The image is still `tracelens:97334810d4ec` (`sha256:a3a6f68d…4ac8`), because the frontend already used relative URLs.

**Local, before deployment** (production image, Compose file and Caddyfile, with the real CareerOS image):

| Check | Result |
|---|---|
| `scripts/verify_routing.sh` | all routes passed; API 31/31 under `/tracelens/`; largest score difference from the baseline 2.4e-07 |
| Browser journey / request behaviour | 56/56 / 11/11 |
| pytest / watchdog scenarios | 143 passed / 19 passed |
| `apply-config.sh` over HTTPS (local CA) | apply, explicit rollback, automatic rollback from a wrong route, refusal of an invalid file, detaching and re-attaching CareerOS: all as intended |
| Rollback image `28a5744b7923` | all routes passed; scores within tolerance. It returns the verdict labels used before 2026-12-10, so the two label checks fail as expected |

**Production** (applied 03:46:28 UTC; backup `/opt/tracelens/backups/20261221T034312Z`):

| Check | Result |
|---|---|
| Interruption while applying (probe about every 0.8 s) | TraceLens about 23 s; CareerOS one failed probe |
| Analysis of the two baseline images, before and after | every response field identical except `inference_seconds` |
| `verify_public.sh 16.178.65.23` | ALL PASSED: public routes, API 31/31, browser 56/56, request behaviour 11/11, in-flight cap, rate limit |
| `docker compose restart` | `/tracelens/api/ready` 200 again after 19 s; same certificate; API 31/31 and all routes passed again |
| CareerOS | container not restarted; response headers and bodies identical before and after, apart from the random session cookie; page loads and refreshes in Chrome. Its AI features were not exercised. It logs one console 404 for `/favicon.ico`, as it did before the move |
| Certificate | Let's Encrypt YE1, serial `05F1B11039137147B6BAF9D7EC217A656071`, 2026-12-20 10:58:25 → 2026-12-27 02:58:24 UTC. Caddy's log shows it was renewed automatically; the next renewal is scheduled for 2026-12-23 20:41 UTC |
| Watchdogs | both `OK` at 03:50 UTC, the first run on the new configuration |

The obsolete `interest-cohort` token was removed from TraceLens's `Permissions-Policy` header, because Chrome 159 reports it as an error. CareerOS's header still has it.

### Cleanup after the move (2026-12-21)

| Check | Result |
|---|---|
| Merge and uptime workflow | PR #5 merged as `40cdacf` (04:10 UTC). The updated workflow passed on that commit: manual [run 50726341469](https://github.com/srivishnumahendran/TraceLens/actions/runs/50726341469) (04:12 UTC). A scheduled run on it had not happened yet |
| Users of the root `/api/*` URLs | Caddy's access log had no requests after 03:58 UTC (checked 04:14 UTC). The earlier ones came from this migration's own checks |
| Local rehearsal | all routes passed, API 31/31. `apply-config.sh` applied the change, rolled back to the previous layout, and rolled back to the original layout with TraceLens at `/` |
| Applied | 04:21:06 UTC; backup `/opt/tracelens/backups/20261221T042032Z`. The TraceLens container was not restarted |
| Production routes | all passed: `/api/ready`, `/api/analyze` and `/guardianswarm/` return 404; `/` still returns 302 to `/tracelens/` |
| TraceLens in production | API 31/31, browser 56/56, request behaviour 11/11; largest score difference from the baseline 4.2e-07 |
| CareerOS in production | release `0c78ce1e22ca-careeros` (adds a favicon); no console messages in Chrome. A synthetic candidate went through extraction, job retrieval, analysis, CV generation, design, CV review and PDF with live Gemini (7 requests; 16 of 16 CV claims grounded) |

The obsolete `interest-cohort` token was also removed from CareerOS's `Permissions-Policy` header.
