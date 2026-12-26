# Stage 1: Build kubernetes plugin from source
# 플러그인 go.mod 의 `go 1.26.0` 지시어를 만족하는 버전으로 고정한다.
# golang 이미지는 GOTOOLCHAIN=local 이 기본이라, 이후 go.mod 가 더 앞서가도 빌드되도록 auto 를 명시한다.
FROM golang:1.27.5-alpine3.25 AS builder
ENV GOTOOLCHAIN=auto
RUN apk add --no-cache git
RUN git clone --depth 1 --branch v1.8.0 https://github.com/turbot/steampipe-plugin-kubernetes.git /src
WORKDIR /src
RUN go build -o steampipe-plugin-kubernetes.plugin .

# Stage 2: Steampipe CLI on a maintained base
# turbot/steampipe 이미지는 0.22.0 에서 배포가 끊겼다. 그 이미지의 Dockerfile 과 같은 구성
# (uid 9193, gid 0, /workspace, 포트 9193)을 유지하고 CLI 만 GitHub 릴리스에서 받는다.
# Steampipe 2.x 의 Postgres 확장은 glibc 2.34 이상이 필요하다(Alpine 불가).
FROM debian:trixie-20261218-slim
ARG TARGETARCH
ARG STEAMPIPE_VERSION=2.6.0
ARG STEAMPIPE_SHA256_AMD64=786149cb4b43aca42e90c2a5f13072af36e0c4ac2d491274da58dcbaa943a50e
ARG STEAMPIPE_SHA256_ARM64=6b7fb08e43580c837d6201762a9379de00b9cd72567e0401cce1863149c16400

RUN useradd --system --uid 9193 --gid 0 --create-home --shell /bin/false steampipe \
 && mkdir /workspace && chown steampipe:0 /workspace

RUN set -eu; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates curl; \
    case "$TARGETARCH" in \
      amd64) sha="$STEAMPIPE_SHA256_AMD64" ;; \
      arm64) sha="$STEAMPIPE_SHA256_ARM64" ;; \
      *) echo "unsupported arch: $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/steampipe.tar.gz "https://github.com/turbot/steampipe/releases/download/v${STEAMPIPE_VERSION}/steampipe_linux_${TARGETARCH}.tar.gz"; \
    echo "$sha  /tmp/steampipe.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/steampipe.tar.gz -C /usr/local/bin steampipe; \
    rm /tmp/steampipe.tar.gz; \
    apt-get purge -y --auto-remove curl; \
    rm -rf /var/lib/apt/lists/*

USER steampipe:0
WORKDIR /workspace
ENV STEAMPIPE_UPDATE_CHECK=false \
    STEAMPIPE_TELEMETRY=none

# 한 번 띄웠다 내려 내장 Postgres 와 FDW 를 이미지에 넣는다(파드 시작 때 내려받지 않도록).
# 이때 생긴 비밀번호와 TLS 키는 지운다. 컨테이너가 시작할 때 새로 만든다.
RUN steampipe service start && steampipe service stop \
 && cd /home/steampipe/.steampipe \
 && rm -f internal/.passwd db/*/data/root.crt db/*/data/root.key db/*/data/server.crt db/*/data/server.key

COPY --from=builder --chown=9193:0 /src/steampipe-plugin-kubernetes.plugin /home/steampipe/.steampipe/plugins/hub.steampipe.io/plugins/turbot/kubernetes@latest/
RUN echo '{"plugins":{"hub.steampipe.io/plugins/turbot/kubernetes@latest":{"install_date":"2026-12-26","version":"1.8.0"}},"struct_version":20220411}' \
    > /home/steampipe/.steampipe/plugins/versions.json

EXPOSE 9193
ENTRYPOINT ["steampipe"]
