# Scripts

## Current (TraceLens)

| Script | Purpose |
|---|---|
| `verify_docker.sh` | Builds the image from committed sources, then: cold and warm start, API and regression checks, import hygiene inside the container, browser journey, request-behaviour tests, restart. On success it writes the release archive and its checksum to `outputs/api/release/`. |
| `verify_routing.sh` | Runs the production Compose file and Caddyfile locally over HTTP and checks every public route (TraceLens, CareerOS or a stub, the root redirect, 404s), then the API checks under `/tracelens/`. Also runs in CI. |
| `verify_setup.py` | Checks the local Python environment. |

Deployment scripts are in [`deploy/lightsail/`](../deploy/lightsail/RUNBOOK.md).

## Research (training and evaluation; need datasets and usually a GPU)

`aggregate_stage1_results.py`, `archive_report_evidence.py`, `inspect_datasets.py` and `verify_clearml_datasets.py`.

## Historical: do not run

These one-off scripts patched or restarted the **old single-file** `api_server.py` and frontend on SageMaker during the research handover. They are kept unchanged as part of the research record. TraceLens v1.1 moved the service into `server/`, so these scripts would fail or damage the current code:

`apply_fast_improvements.py`, `apply_visual_improvements.py`, `install_qwen_observer_v2.py`, `fix_frontend_labels.py`, `restart_and_test_fast_improvements.py`, `run_fast_improvements.sh` and `run_qwen_v2_fast.sh`.
