# TraceLens

**Look closer at how an image was made.** TraceLens is a web app that estimates whether an image is AI-generated and, separately, shows candidate visual evidence: which artifact categories a second model scores highly, and which coarse image regions it scores highest. A person can then inspect the image instead of trusting a single number. The candidate evidence comes from a different model and does not explain the detector's score.

> **Research prototype.** Predictions and highlighted regions are model outputs, not proof of an image's origin. Do not use TraceLens as a forensic certification service.

**Live demo:** <https://16.178.65.23/tracelens/> · full public verification on 2026-12-21 (`tests/e2e/verify_public.sh`), with normal certificate validation. It runs on a single small CPU server, so an analysis takes about 2 seconds and only two can be in progress at once. The certificate is a short-lived (about 6-day) Let's Encrypt certificate for the IP address. Caddy renews it automatically (production renewals verified on 10 and 13 December 2026); if the demo is down, see [docs/BUILD_STATUS.md](docs/BUILD_STATUS.md). Technical completion record: [docs/COMPLETION_RECORD.md](docs/COMPLETION_RECORD.md).

*Historical screenshots from release `28a5744b7923` (2026-12-07). They predate the 2026-12-10 wording change, so they show the older result labels; the live app now says "Flagged as AI-generated" / "Not flagged as AI-generated".*

![TraceLens result view: model prediction, artifact signal, candidate regions and side-by-side evidence](docs/screenshots/after/desktop-result.png)

<p>
  <img alt="TraceLens in dark mode" src="docs/screenshots/after/desktop-dark.png" width="64%">
  <img alt="TraceLens on a phone" src="docs/screenshots/after/mobile.png" width="26%">
</p>

## What it does

1. **Prediction.** A DeiT-Tiny classifier (Stage 1) gives an *AI-generated model score* and a verdict against a fixed threshold (0.514108) chosen on internal validation data.
2. **Candidate evidence.** A separate region-aware DeiT-Tiny model (Stage 2) scores seven artifact categories (edge/shape, texture, colour, symbol/text, semantic, commonsense, physics), each against its own threshold chosen on a 138-image validation split (some of these thresholds flag Texture and Semantics on most images). It also produces a 14 × 14 map of sigmoid scores, which are coarse candidate regions rather than precise localisation. The app shows an overlay, the score map on a fixed scale, outlines of cells above the localisation threshold, and an unaltered crop.
3. **Language observation (optional, experimental).** On a GPU server, Qwen2.5-VL can describe the crop. It never changes the prediction. It is **off** in the CPU deployment.

The three outputs are kept visibly separate in the UI and in the downloadable report. Stage 2 does not explain Stage 1, and neither proves origin.

## Quick start

**Docker (any OS, CPU):**

```bash
docker compose up --build -d          # first build takes a few minutes
open http://127.0.0.1:8502/           # container is "healthy" once the models are loaded and a test inference has passed
```

**Native on macOS/Linux (Python 3.12, Node 20+):**

```bash
python3.12 -m venv .venv && source .venv/bin/activate
pip install -r requirements-cpu-macos-intel.txt     # Intel Mac; on Linux use requirements-docker.txt (+ -c requirements-docker.lock.txt)
npm --prefix frontend ci && npm --prefix frontend run build
TRACELENS_WARMUP=1 uvicorn api_server:app --host 127.0.0.1 --port 8502 --workers 1
```

**Frontend development:** run the backend as above, then `npm --prefix frontend run dev`. Vite forwards `/api` to `127.0.0.1:8502`.

The GPU research setup (training, Qwen, SageMaker) is documented in [docs/research/handover/HANDOVER_GUIDE_2026-10-20.md](docs/research/handover/HANDOVER_GUIDE_2026-10-20.md).

## Architecture

```
Browser (React + TypeScript)
   │  HTTPS
   ▼
Caddy 2.11  (public deployment: Let's Encrypt certificate for the server's IP; HTTP→HTTPS; 25 MB body cap)
   │  /tracelens/* → prefix stripped; the same proxy serves other apps under their own paths
   │  HTTP on a private Docker network
   ▼
FastAPI + uvicorn (1 worker)  ── serves the built React app at /  and the JSON API at /api
   │  thread pool, one analysis at a time (model lock); at most 2 in flight; 20/min per visitor
   ▼
PyTorch CPU: Stage 1 DeiT-Tiny detector + Stage 2 region model (loaded once, warmed up at start)
```

Uploads exist only for the duration of the request: in memory, or in a temporary file for uploads over 1 MB (the web framework's upload spooling), deleted when the request ends. The app stores no images or results and has no database. Server logs record client IP addresses and request times. `/api/health` reports liveness and capabilities; `/api/ready` returns 200 only after the models are loaded **and** a complete inference has succeeded.

## Repository layout

| Path | Contents |
|---|---|
| `frontend/` | React 19 + TypeScript UI ([frontend/README.md](frontend/README.md)) |
| `server/` | Web service: `config`, `guards` (rate limit, in-flight cap), `inference` (model loading, decoding), `presentation` (response and evidence images), `readiness`, `routes`, `app` |
| `api_server.py` | Compatible entry point (`uvicorn api_server:app`) |
| `src/` | Research code: models, training, evaluation, evidence extraction, report builder, optional VLM |
| `checkpoints/` | Trained weights. Only the two production checkpoints are shipped in the image |
| `tests/` | `pytest` unit, API and inference-regression tests; `e2e/` black-box API, browser and request-behaviour tests; `deploy/` watchdog scenarios |
| `deploy/lightsail/` | AWS Lightsail deployment: Compose stack, Caddyfile, provisioning, shipping, watchdog, [RUNBOOK](deploy/lightsail/RUNBOOK.md) |
| `docs/` | [Build status](docs/BUILD_STATUS.md), [evidence log](docs/EVIDENCE.md), architecture, recorded results, [research record](docs/research/README.md) |
| `outputs/` | Saved research outputs. Names such as `stepNN_*` are historical; see the research record |

## Models, checkpoints and provenance

| Checkpoint | Role | SHA-256 |
|---|---|---|
| `checkpoints/deit_tiny_detector.pt` | Stage 1 detector, threshold 0.514108 | `40a30bf116466afcd6a402e2d51b61607f69f811fa46b351bfe6459082858127` |
| `checkpoints/deit_region_calibrated.pt` | Stage 2 region model (epoch 21, best spatial AP), category thresholds `[0.53, 0.16, 0.53, 0.82, 0.13, 0.57, 0.2]`, localisation threshold 0.14 | `e34135cec2b346050e9c35831e121566318af95969dfdd200d89974045dbc5fc` |

Model cards (lineage, data roles, results, failure modes, reproduction): [Stage 1](docs/MODEL_CARD_STAGE1.md) · [Stage 2](docs/MODEL_CARD_STAGE2.md). Both load with `strict=True` and `weights_only=True`. TraceLens did not retrain or change any model, threshold or prediction. CPU inference reproduces the saved GPU predictions for the two baseline images within 1e-3 (exact verdict, category and region count), and every test run checks this.

## Evaluation and limitations

Recorded on saved SageMaker runs (details and caveats: [docs/REPORT_RESULTS.md](docs/REPORT_RESULTS.md)):

- **Stage 1 (Tiny-GenImage), clean images:** DeiT-Tiny AUROC 0.9725 on internal validation (used for selection). On the separate 7,000-image evaluation split: AUROC 0.9458, accuracy 0.8766 (fake recall 83 %, real-image false-positive rate 7.9 %), and **AUROC 0.8740 on generators withheld from training** (Midjourney, Wukong). Re-run on CPU on 2026-12-09 with identical confusion matrices.
- **Stage 2 (X-AIGD), clean images:** on the 138-image validation split that selected the epoch and all thresholds: category macro F1 0.514 at the deployed thresholds (0.445 at a fixed 0.5), global spatial AP 0.226, pointing accuracy 0.405. On the 2,419-image test split (inspected during earlier development, so not blind; 8 of 13 generators unseen): macro F1 0.382, spatial AP 0.200, pointing 0.352. Rare categories (colour, commonsense, physics) have test F1 0.11–0.16.
- **VLM:** qualitative only. It has produced unsupported claims (e.g. a "headless" statue), so it is experimental and off by default.

Known limits: unseen generators, edited or recompressed photos, and images far from the training distribution. **Stage 1 perturbation sensitivity** is separate from its clean performance. A test on synthetic degradations (2026-12-09) gave these AUROC drops: about 0.10–0.25 under JPEG recompression (quality 90–50), up to 0.25 for withheld generators under added noise. JPEG recompression also lowers scores for AI-generated images (fake recall 25 % at quality 50), and strong downscaling (≤128 px) or blur makes most real photos score as AI-generated. Real and fake test images also differ in format and size, so part of the detector's signal may be compression or size cues ([details](docs/REPORT_RESULTS.md)). **Stage 2:** its regions are coarse 14 × 14 candidates (peak cell inside the annotation for 35 % of annotated test maps), not precise localisation; Semantics and Texture are flagged on most test images, and Symbol/text recall is 0.30. Stage 2 perturbation testing and confidence intervals were not performed and are outside this release's evaluation scope. All figures are single-run point estimates without significance tests. Scores are not calibrated probabilities. No independent external validation has been done. Which files support each figure: [docs/RESEARCH_AUDIT.md](docs/RESEARCH_AUDIT.md).

## API

| Endpoint | Description |
|---|---|
| `GET /api/health` | Liveness, version, device, `vlm_enabled`, readiness state, limits |
| `GET /api/ready` | 200 when the models are loaded and an inference has succeeded, otherwise 503 with `state` |
| `POST /api/analyze` | `multipart/form-data`: `file` (PNG/JPEG/WebP, ≤ 20 MB, ≤ 20 MP), `include_vlm` (bool). Returns the verdict label (`Flagged as AI-generated` or `Not flagged as AI-generated`, i.e. `ai_probability ≥ auth_threshold`; before 2026-12-10 the labels were `AI-generated` / `Authentic`), scores, thresholds, seven artifact scores, evidence images (data URLs), report and timings. Errors: 400 undecodable/empty, 413 too large, 415 type, 429 busy or rate-limited (`Retry-After`), 500 inference failure (no internals leaked) |

```bash
curl -F file=@outputs/vlm/step78_live_crops/image_17_original.png -F include_vlm=false http://127.0.0.1:8502/api/analyze | head -c 300
```

On the public deployment these are under `https://16.178.65.23/tracelens/api/`.

## Testing

```bash
pip install -r requirements-dev.txt
pytest -q                                   # unit, API and CPU inference regression (uses the real checkpoints)
ruff check server api_server.py tests/test_server.py
npm --prefix frontend run lint && npm --prefix frontend run build
bash scripts/verify_docker.sh               # full container verification and release archive (Docker + Chrome)
bash scripts/verify_routing.sh <image-tag>  # production proxy routing under /tracelens/, rehearsed locally (Docker)
```

Browser tests drive the locally installed Google Chrome with `playwright-core` (`npm --prefix tests/e2e ci`):

- `tests/e2e/dashboard_journey.mjs` covers the full journey.
- `tests/e2e/request_behaviour.mjs` covers stale responses, image replacement, "stop waiting", timeout, 429 and network errors.

GitHub Actions ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs lint, type-check, pytest, the watchdog scenarios, a container build and the production routing rehearsal on every push and PR. It uses no cloud credentials.

## Deployment

One AWS Lightsail instance in Sydney (2 GB, 2 vCPU, US$12/month), with Docker Compose running Caddy plus the app, and a publicly trusted Let's Encrypt certificate for the static IP (no domain needed). TraceLens is served at `/tracelens/`, because the server also hosts another app; `/` redirects there temporarily. The app itself is path-independent: Caddy strips the prefix, and local runs stay at `/`. The image is built and verified locally, then shipped as a checksummed archive. Provisioning, operations, costs, rollback and teardown: [deploy/lightsail/RUNBOOK.md](deploy/lightsail/RUNBOOK.md).

## Contributing

Issues and pull requests are welcome. Please:

- keep model changes separate from app changes;
- never change thresholds or checkpoints without new validation evidence;
- run the tests above;
- keep claims in the UI and docs to what has been measured.

Do not commit credentials, datasets or user images.

## Credits and licence

TraceLens and the research it builds on, **Evidence-Based AI Image Forensics using Vision-Language Models** (a UTS 32040 Industry Project, 2026), were carried out by the repository owner alone. The research record is in [docs/research/](docs/research/README.md). Datasets, pretrained weights and their notices are credited in [ATTRIBUTION.md](ATTRIBUTION.md): X-AIGD (Xiao et al., 2026; CC BY 4.0 per its card), whose images appear in `outputs/` and the screenshots, and Tiny-GenImage (CC BY-NC-SA 4.0 per its card), used to train Stage 1.

**No licence has been chosen for this repository yet**, so the default "all rights reserved" applies until a `LICENSE` file is added. Third-party components keep their own licences: PyTorch, timm/DeiT, FastAPI, React, Vite, lucide and Caddy, plus Qwen2.5-VL and the Tiny-GenImage and X-AIGD datasets. The checkpoints' reuse terms are undecided; check each upstream licence or card before reusing weights or data. Confirmed facts and open questions: [docs/LICENSING.md](docs/LICENSING.md).
