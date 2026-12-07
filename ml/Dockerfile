# One image for both jobs: `python -m uas.train` and `python -m uas.serve`.
# Pin the base by digest before relying on it (docker inspect ... RepoDigests).

# --- build: pip exists only in this stage -------------------------------------
FROM python:3.15-slim AS build
WORKDIR /build
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

# --- runtime -----------------------------------------------------------------------
FROM python:3.15-slim

LABEL org.opencontainers.image.source="https://github.com/Arun-Singh-Chauhan-09/omnisent-sovereign-ml-platform" \
      org.opencontainers.image.description="Airspace track classifier: training + serving (portfolio project, not affiliated with Omnisent)"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONPATH=/app

# Patch OS packages and remove pip: nothing is installed at runtime, and pip's
# vendored libraries are a common source of HIGH CVEs in image scans.
RUN apt-get update \
    && apt-get -y --no-install-recommends upgrade \
    && rm -rf /var/lib/apt/lists/* \
    && python -m pip uninstall -y pip \
    && rm -rf /usr/local/lib/python3.*/ensurepip

COPY --from=build /install /usr/local

WORKDIR /app
COPY --chmod=0555 uas ./uas

USER 10001:10001
EXPOSE 8080
CMD ["python", "-m", "uas.serve"]
