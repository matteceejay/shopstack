"""Regression test: injected faults must show up in the RED metrics.

Canary analysis decides whether a new version is healthy by reading
http_requests_total from Prometheus. If fault injection sat outside the metrics
middleware, a broken canary would report zero errors and be promoted.

Runs in a fresh Python process: the metrics library registers its counters once
per process, and the other tests in this folder have already built an app.
"""

import subprocess
import sys
import textwrap

SCRIPT = textwrap.dedent(
    """
    import os
    os.environ["FAULT_ERROR_RATE"] = "1.0"  # every request fails

    from fastapi.testclient import TestClient
    from prometheus_client import REGISTRY
    from shopstack_common.app_factory import create_app

    app = create_app("fault-metrics-test")

    @app.get("/boom-check")
    def boom_check():
        return {"ok": True}

    client = TestClient(app)
    for _ in range(3):
        assert client.get("/boom-check").status_code == 500

    counted = REGISTRY.get_sample_value(
        "http_requests_total", {"handler": "/boom-check", "method": "GET", "status": "500"}
    )
    assert counted == 3, f"expected 3 counted 500s, metrics saw {counted}"
    print("OK")
    """
)


def test_injected_500s_are_counted():
    result = subprocess.run(
        [sys.executable, "-c", SCRIPT], capture_output=True, text=True, timeout=60
    )
    assert result.returncode == 0, result.stdout + result.stderr
    assert result.stdout.strip().endswith("OK")
