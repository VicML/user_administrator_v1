FROM node:22-bookworm AS node
FROM ghcr.io/astral-sh/uv:0.13.7 AS uv
FROM hashicorp/terraform:1.17.3 AS terraform
FROM eclipse-temurin:25-jre-noble

COPY --from=node /usr/local/ /usr/local/
COPY --from=uv /uv /uvx /bin/
COPY --from=terraform /bin/terraform /usr/local/bin/terraform
ENV PATH="/root/.local/bin:/app/.venv/bin:$PATH" \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON=3.13 \
    PYTHONUNBUFFERED=1

RUN npm install --global firebase-tools@15.39.0
WORKDIR /app
COPY pyproject.toml uv.lock .python-version ./
RUN uv python install 3.13 && uv sync --frozen --all-groups
COPY app ./app
COPY tests ./tests
COPY scripts ./scripts
COPY ci ./ci
COPY cloudbuild.yaml cloudbuild-prod.yaml cloudbuild-pr.yaml ./
COPY infra ./infra
COPY firebase.json ./firebase.json
COPY firestore ./firestore

ENTRYPOINT ["bash", "ci/run_release_checks.sh"]
