"""One way to build every service: same health checks, metrics, logs and fault injection.

This is the start of a "golden path" - every service gets the same operational
behaviour for free, which matters later for canary analysis, SLOs and chaos tests.
"""

import asyncio
import os
import random
from collections.abc import Callable
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from prometheus_client import Gauge
from prometheus_fastapi_instrumentator import Instrumentator

from shopstack_common.logging_setup import APP_VERSION, SERVICE_NAME, get_logger, setup_logging

log = get_logger(__name__)

APP_INFO = Gauge("shopstack_app_info", "Running service and version", ["service", "version"])

SKIP_PATHS = {"/healthz", "/readyz", "/metrics"}


def create_app(
    title: str,
    readiness_check: Callable[[], None] | None = None,
    on_startup: Callable[[], None] | None = None,
    on_shutdown: Callable[[], None] | None = None,
) -> FastAPI:
    setup_logging()

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        if on_startup:
            on_startup()
        APP_INFO.labels(service=SERVICE_NAME, version=APP_VERSION).set(1)
        log.info("service started")
        yield
        if on_shutdown:
            on_shutdown()
        log.info("service stopped")

    app = FastAPI(title=title, version=APP_VERSION, lifespan=lifespan)

    # Fault injection, controlled by env vars. Used to prove that a bad canary is
    # rolled back automatically and to run chaos experiments.
    #
    # ORDER MATTERS: Starlette wraps the most recently added middleware around the
    # others. This must be registered BEFORE the metrics instrumentator, so the
    # instrumentator is the outer layer and counts injected 500s and latency.
    # (Registered the other way round, a broken canary would look healthy.)
    fault_latency_ms = int(os.getenv("FAULT_LATENCY_MS", "0"))
    fault_error_rate = float(os.getenv("FAULT_ERROR_RATE", "0"))

    if fault_latency_ms or fault_error_rate:
        log.warning(
            "fault injection enabled",
            extra={"fault_latency_ms": fault_latency_ms, "fault_error_rate": fault_error_rate},
        )

        @app.middleware("http")
        async def inject_faults(request: Request, call_next):
            if request.url.path in SKIP_PATHS:
                return await call_next(request)
            if fault_latency_ms:
                await asyncio.sleep(fault_latency_ms / 1000)
            if fault_error_rate and random.random() < fault_error_rate:
                return JSONResponse({"detail": "injected fault"}, status_code=500)
            return await call_next(request)

    # RED metrics (rate, errors, duration) for every route.
    # http_requests_total and http_request_duration_seconds feed canary analysis + SLOs.
    Instrumentator(
        should_group_status_codes=False,
        excluded_handlers=list(SKIP_PATHS),
    ).instrument(app).expose(app, endpoint="/metrics", include_in_schema=False)

    @app.get("/healthz", include_in_schema=False)
    def healthz():
        """Liveness: the process is up."""
        return {"status": "ok", "service": SERVICE_NAME, "version": APP_VERSION}

    @app.get("/readyz", include_in_schema=False)
    def readyz():
        """Readiness: dependencies are reachable, safe to send traffic."""
        if readiness_check:
            try:
                readiness_check()
            except Exception as exc:  # noqa: BLE001
                log.warning("readiness check failed", extra={"error": str(exc)})
                return JSONResponse({"status": "not ready", "error": str(exc)}, status_code=503)
        return {"status": "ready"}

    return app
