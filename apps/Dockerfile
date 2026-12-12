# syntax=docker/dockerfile:1.7@sha256:a57df69d0ea827fb7266491f2813635de6f17269be881f696fbfdf2d83dda33e
# One Dockerfile for every Python service (golden path).
#   docker build -f apps/Dockerfile --build-arg SERVICE=catalog apps/
# Small, non-root, no build tools in the final image.

ARG PYTHON_IMAGE=python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016

# ---------- build stage: install dependencies into a virtualenv ----------
FROM ${PYTHON_IMAGE} AS build
ARG SERVICE
ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_CONSTRAINT=/build/constraints.txt
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"
WORKDIR /build
COPY constraints.txt ./constraints.txt
COPY common/ ./common/
COPY ${SERVICE}/requirements.txt ./requirements.txt
RUN pip install ./common -r requirements.txt \
 && opentelemetry-bootstrap -a install

# ---------- runtime stage ----------
FROM ${PYTHON_IMAGE} AS runtime
ARG SERVICE
ARG VERSION=dev
ARG APP_CMD="uvicorn app.main:app --host 0.0.0.0 --port 8000"
ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    APP_VERSION=${VERSION} \
    APP_CMD=${APP_CMD}
# NEW: apply Debian security updates published after the base image was built
# (e.g. openssl 3.5.10, zstd deb13u1). Keeps the Trivy gate green without ignores.
# APT_CACHE_BUST changes every CI run (github.run_id), so this layer is never
# reused from the build cache and always picks up the latest Debian fixes.
ARG APT_CACHE_BUST=local
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/*
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --no-create-home app
WORKDIR /app
COPY --from=build /opt/venv /opt/venv
COPY ${SERVICE}/ ./
USER 10001
EXPOSE 8000
# exec keeps the app as PID 1 so it receives SIGTERM directly (graceful shutdown)
CMD ["sh", "-c", "exec opentelemetry-instrument $APP_CMD"]
