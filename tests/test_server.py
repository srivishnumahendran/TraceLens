"""Tests for the TraceLens web service (server/ package).

Fast tests need no checkpoints. Tests marked `needs_checkpoints` run real CPU inference and
are skipped automatically when the two production checkpoints are absent (e.g. in CI).
"""

import io
import json
import subprocess
import sys
from pathlib import Path

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient
from PIL import Image

from server import config, guards, inference, readiness
from server.app import create_app

ROOT = Path(__file__).resolve().parent.parent
HAVE_CHECKPOINTS = config.DETECTOR_CHECKPOINT.is_file() and config.REGION_CHECKPOINT.is_file()
needs_checkpoints = pytest.mark.skipif(not HAVE_CHECKPOINTS, reason="production checkpoints not present")
BASELINE = ROOT / "outputs/vlm/step78_live_crops/summary.json"


def png_bytes(size=(64, 64), colour=(120, 130, 140)):
    buffer = io.BytesIO()
    Image.new("RGB", size, colour).save(buffer, format="PNG")
    return buffer.getvalue()


# --- import hygiene ------------------------------------------------------------------------


def test_cpu_server_import_does_not_pull_optional_packages():
    """CV-only serving must not need dataset loaders, VLM or GPU quantisation packages."""
    code = (
        "import sys, json, api_server; "
        "print(json.dumps([m for m in ('datasets', 'pyarrow', 'sklearn', 'clearml', 'transformers', "
        "'qwen_vl_utils', 'bitsandbytes', 'accelerate') if m in sys.modules]))"
    )
    out = subprocess.run([sys.executable, "-c", code], cwd=ROOT, capture_output=True, text=True, check=True)
    assert json.loads(out.stdout.strip().splitlines()[-1]) == []


def test_research_constants_are_shared():
    from src.constants import IMAGENET_MEAN, IMAGENET_STD

    assert IMAGENET_MEAN == (0.485, 0.456, 0.406)
    assert IMAGENET_STD == (0.229, 0.224, 0.225)


def test_csp_hash_matches_inline_theme_script():
    """The public CSP (Caddyfile) allows exactly the inline script in frontend/index.html."""
    import base64
    import hashlib
    import re

    scripts = re.findall(r"<script>(.*?)</script>", (ROOT / "frontend/index.html").read_text(), re.S)
    caddyfile = (ROOT / "deploy/lightsail/Caddyfile").read_text()
    assert len(scripts) == 1
    digest = base64.b64encode(hashlib.sha256(scripts[0].encode()).digest()).decode()
    assert f"'sha256-{digest}'" in caddyfile


# --- guards --------------------------------------------------------------------------------


def test_rate_limiter_sliding_window_per_client():
    limiter = guards.RateLimiter(per_minute=2)
    assert not limiter.limited("a", now=0)
    assert not limiter.limited("a", now=1)
    assert limiter.limited("a", now=2)  # third within 60 s
    assert not limiter.limited("b", now=2)  # other clients unaffected
    assert not limiter.limited("a", now=61.5)  # oldest entry expired


def test_rate_limiter_off_when_zero():
    limiter = guards.RateLimiter(per_minute=0)
    assert not any(limiter.limited("a", now=i) for i in range(100))


def test_rate_limiter_forgets_idle_clients():
    limiter = guards.RateLimiter(per_minute=5, max_clients=3)
    for i in range(5):
        limiter.limited(f"c{i}", now=0)
    limiter.limited("new", now=120)
    assert set(limiter._recent) == {"new"}


def test_in_flight_limiter_rejects_and_releases():
    limiter = guards.InFlightLimiter(limit=1)
    with limiter:
        with pytest.raises(HTTPException) as caught, limiter:
            pass
        assert caught.value.status_code == 429
        assert caught.value.headers["Retry-After"] == "5"
    assert limiter.pending == 0
    with pytest.raises(RuntimeError), limiter:
        raise RuntimeError("analysis failed")
    assert limiter.pending == 0  # released even when the analysis raises


# --- HTTP API (no checkpoints needed) -------------------------------------------------------


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setattr(guards, "rate_limiter", guards.RateLimiter(0))
    monkeypatch.setattr(guards, "in_flight", guards.InFlightLimiter(2))
    with TestClient(create_app()) as test_client:
        yield test_client


def test_health_reports_capabilities(client):
    body = client.get("/api/health").json()
    assert body["status"] == "ok" and body["app"] == "TraceLens"
    assert body["vlm_enabled"] is False
    assert body["limits"]["max_upload_mb"] == 20
    assert body["device"] in {"cpu", "cuda"}


def test_ready_is_503_until_an_inference_succeeds(client, monkeypatch):
    monkeypatch.setitem(readiness.STATE, "state", "warming_up")
    response = client.get("/api/ready")
    assert response.status_code == 503 and response.json()["state"] == "warming_up"


@pytest.mark.parametrize(
    "payload, content_type, status",
    [
        (b"hello", "text/plain", 415),
        (b"", "image/png", 400),
        (b"not really a png", "image/png", 400),
    ],
)
def test_invalid_uploads(client, payload, content_type, status):
    response = client.post("/api/analyze", files={"file": ("x", payload, content_type)})
    assert response.status_code == status
    assert isinstance(response.json()["detail"], str)


def test_oversized_upload_is_413(client):
    big = b"\0" * (config.MAX_UPLOAD_BYTES + 1)
    response = client.post("/api/analyze", files={"file": ("big.png", big, "image/png")})
    assert response.status_code == 413


def test_rate_limit_returns_429_with_retry_after(client, monkeypatch):
    monkeypatch.setattr(guards, "rate_limiter", guards.RateLimiter(1))
    first = client.post("/api/analyze", files={"file": ("x.txt", b"x", "text/plain")})
    second = client.post("/api/analyze", files={"file": ("x.txt", b"x", "text/plain")})
    assert first.status_code == 415
    assert second.status_code == 429 and second.headers["retry-after"] == "60"


def test_busy_server_returns_429_and_does_not_leak_slots(client, monkeypatch):
    limiter = guards.InFlightLimiter(1)
    monkeypatch.setattr(guards, "in_flight", limiter)
    limiter.pending = 1  # simulate one analysis already running
    busy = client.post("/api/analyze", files={"file": ("a.png", png_bytes(), "image/png")})
    assert busy.status_code == 429 and busy.headers["retry-after"] == "5"
    limiter.pending = 0
    rejected = client.post("/api/analyze", files={"file": ("a.txt", b"x", "text/plain")})
    assert rejected.status_code == 415 and limiter.pending == 0


def test_internal_error_is_generic_500(client, monkeypatch):
    def boom(*_args):
        raise RuntimeError("secret internal detail")

    monkeypatch.setattr(inference, "analyze_sync", boom)
    response = client.post("/api/analyze", files={"file": ("a.png", png_bytes(), "image/png")})
    assert response.status_code == 500
    assert "secret" not in response.text and "RuntimeError" in response.json()["detail"]


def test_head_index_is_allowed(client):
    assert client.head("/").status_code in {200, 503}  # 503 only when the React build is missing


def test_app_works_under_a_public_path_prefix():
    """Production: Caddy strips /tracelens and uvicorn (UVICORN_ROOT_PATH) puts it back as root_path."""
    with TestClient(create_app(), root_path="/tracelens", follow_redirects=False) as prefixed:
        assert prefixed.get("/tracelens/api/health").status_code == 200
        redirect = prefixed.get("/tracelens/api/health/")
        assert redirect.status_code == 307 and redirect.headers["location"].endswith("/tracelens/api/health")
        assert "/tracelens/openapi.json" in prefixed.get("/tracelens/docs").text


# --- real CPU inference (checkpoints required) ---------------------------------------------


@needs_checkpoints
@pytest.mark.skipif(not BASELINE.is_file(), reason="saved baseline not present")
@pytest.mark.parametrize("index", [17, 0])
def test_refactored_inference_matches_saved_baseline(index):
    """Same tolerance as tests/e2e/verify_api.py: exact labels and counts, |delta| <= 1e-3."""
    expected = next(item for item in json.loads(BASELINE.read_text()) if item["image_index"] == index)
    image = inference.prepare_image((BASELINE.parent / f"image_{index}_original.png").read_bytes())
    result = inference.analyze_sync(image, False)
    # The saved baseline records the pre-2026-12-10 labels for the same decision rule.
    legacy = {"AI-generated": "Flagged as AI-generated", "Authentic": "Not flagged as AI-generated"}
    assert result["verdict"] == legacy[expected["cv_verdict"]]
    assert result["artifact_category"] == expected["artifact_category"]
    assert result["evidence_regions"] == expected["evidence_regions"]
    assert abs(result["ai_probability"] - expected["ai_probability"]) <= 1e-3
    assert abs(result["artifact_score"] - expected["artifact_probability"]) <= 1e-3


@needs_checkpoints
def test_vlm_request_on_cpu_server_reports_disabled():
    image = Image.new("RGB", (256, 256), (128, 128, 128))
    result = inference.analyze_sync(image, True)
    assert result["vlm_invoked"] is False
    assert result["vlm_error"] == inference.VLM_DISABLED_MESSAGE
