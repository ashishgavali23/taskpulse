# ---------- Stage 1: builder (installs dependencies) ----------
FROM python:3.12.8-slim-bookworm AS builder
WORKDIR /build
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"
# requirements first: this layer is cached until requirements.txt changes
COPY app/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
 && pip uninstall -y pip \
 && find /opt/venv -type d -name __pycache__ -prune -exec rm -rf {} +

# ---------- Stage 2: final image (small, non-root) ----------
FROM python:3.12.8-slim-bookworm
ARG APP_VERSION=dev
ARG GIT_COMMIT=unknown
LABEL org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.revision="${GIT_COMMIT}"
ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    APP_VERSION="${APP_VERSION}"

RUN groupadd --system app \
 && useradd --system --gid app --no-create-home --shell /usr/sbin/nologin app

RUN python -m pip uninstall -y pip
COPY --from=builder /opt/venv /opt/venv
WORKDIR /app
COPY --chown=app:app app/ .

USER app
EXPOSE 5000
CMD ["gunicorn", "--bind", "0.0.0.0:5000", "--workers", "2", "app:app"]
