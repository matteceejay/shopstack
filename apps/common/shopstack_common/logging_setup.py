"""JSON logs with trace correlation.

OpenTelemetry's logging instrumentation (OTEL_PYTHON_LOG_CORRELATION=true) adds
otelTraceID / otelSpanID to every log record. We print them as trace_id / span_id
so Loki (logs) and Tempo (traces) can be linked in Grafana later.
"""

import json
import logging
import os
import sys
from datetime import datetime, timezone

SERVICE_NAME = os.getenv("OTEL_SERVICE_NAME", "shopstack")
APP_VERSION = os.getenv("APP_VERSION", "dev")

_RESERVED = set(logging.LogRecord("", 0, "", 0, "", (), None).__dict__) | {
    "otelTraceID",
    "otelSpanID",
    "otelServiceName",
    "otelTraceSampled",
    "message",
}


class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        trace_id = getattr(record, "otelTraceID", "0")
        span_id = getattr(record, "otelSpanID", "0")
        payload = {
            "ts": datetime.fromtimestamp(record.created, tz=timezone.utc).isoformat(),
            "level": record.levelname,
            "service": SERVICE_NAME,
            "version": APP_VERSION,
            "logger": record.name,
            "msg": record.getMessage(),
            "trace_id": None if trace_id in ("0", None) else trace_id,
            "span_id": None if span_id in ("0", None) else span_id,
        }
        # Anything passed via logger.info("...", extra={...}) is added as a field
        for key, value in record.__dict__.items():
            if key not in _RESERVED and not key.startswith("_"):
                payload[key] = value
        if record.exc_info:
            payload["exc"] = self.formatException(record.exc_info)
        return json.dumps(payload, default=str)


def setup_logging() -> None:
    level = os.getenv("LOG_LEVEL", "INFO").upper()
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonFormatter())
    root = logging.getLogger()
    root.handlers = [handler]
    root.setLevel(level)
    # Health checks and metric scrapes are noise; keep uvicorn access logs quiet
    logging.getLogger("uvicorn.access").setLevel("WARNING")


def get_logger(name: str) -> logging.Logger:
    return logging.getLogger(name)
