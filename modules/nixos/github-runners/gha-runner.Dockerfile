FROM ghcr.io/actions/actions-runner@sha256:c42d2486c3e48af611257202bf1616cceaa916d5b56d5a1c84a5a138d206e84f

USER root

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        gcc libc6-dev openjdk-17-jdk-headless unzip xz-utils python3 \
        jq pkg-config postgresql postgresql-client zlib1g-dev \
        fontconfig fonts-dejavu-core fonts-liberation fonts-noto-core fonts-roboto-unhinted fonts-urw-base35 \
    && rm -rf /var/lib/apt/lists/*

ARG GH_VERSION=2.103.3
ARG GH_SHA256=e3bafef96328d1a67de3a968bdfe1cc2ffd58cf6aba8b5e201356897ed06bb3d
RUN curl -fsSL -o /tmp/gh.deb "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_amd64.deb" \
    && echo "${GH_SHA256}  /tmp/gh.deb" | sha256sum -c - \
    && apt-get update \
    && apt-get install -y --no-install-recommends /tmp/gh.deb \
    && rm -rf /tmp/gh.deb /var/lib/apt/lists/*

RUN set -eu; \
    mkdir /tmp/clis; \
    cd /tmp/clis; \
    fetch() { \
        curl -fsSL -o "$1" "$3"; \
        echo "$2  $1" | sha256sum -c -; \
    }; \
    fetch pulumi.tgz 39bc0d2427e22ead6039fad7a7337c2fdc53a68b737ccc52dc897d244aaa8853 \
        https://github.com/pulumi/pulumi/releases/download/v3.261.0/pulumi-v3.261.0-linux-x64.tar.gz; \
    fetch nomad.zip 6425e43967bb0b2b4979b0d06da9b06772848b658dae372f1256d51ddcfe53c3 \
        https://releases.hashicorp.com/nomad/2.0.5/nomad_2.0.5_linux_amd64.zip; \
    fetch consul-template.zip 4f3afadcc6612abf55ae7c9c3328955bfeb43becffe15d2972acf0e0a194c339 \
        https://releases.hashicorp.com/consul-template/0.43.1/consul-template_0.43.1_linux_amd64.zip; \
    fetch prometheus.tgz 68727009472a2c02e1ff7f062fd5b3e637285bffc8fc2d340c76fb449d6e0f34 \
        https://github.com/prometheus/prometheus/releases/download/v3.16.0/prometheus-3.16.0.linux-amd64.tar.gz; \
    fetch alertmanager.tgz 265b9d1e55ef0d5306a436018af6d2b686c2ce051f03d968f7464ecb1372a7e8 \
        https://github.com/prometheus/alertmanager/releases/download/v0.34.1/alertmanager-0.34.1.linux-amd64.tar.gz; \
    fetch gitleaks.tgz 5bc41815076e6ed6ef8fbecc9d9b75bcae31f39029ceb55da08086315316e3ba \
        https://github.com/gitleaks/gitleaks/releases/download/v8.21.2/gitleaks_8.21.2_linux_x64.tar.gz; \
    fetch buildkit.tgz b6242896d343100808dcbe37565caf381e0a444a6a83d7255926bb1519248ead \
        https://github.com/moby/buildkit/releases/download/v0.33.0/buildkit-v0.33.0.linux-amd64.tar.gz; \
    mkdir bin; \
    tar -xzf pulumi.tgz -C bin --strip-components=1; \
    unzip -q nomad.zip nomad -d bin; \
    unzip -q consul-template.zip consul-template -d bin; \
    tar -xzf prometheus.tgz -C bin --strip-components=1 prometheus-3.16.0.linux-amd64/promtool; \
    tar -xzf alertmanager.tgz -C bin --strip-components=1 alertmanager-0.34.1.linux-amd64/amtool; \
    tar -xzf gitleaks.tgz -C bin gitleaks; \
    tar -xzf buildkit.tgz bin/buildctl; \
    install -m 755 bin/* /usr/local/bin/; \
    rm -rf /tmp/clis

RUN install -d -o runner -g runner /opt/hostedtoolcache
ENV AGENT_TOOLSDIRECTORY=/opt/hostedtoolcache RUNNER_TOOL_CACHE=/opt/hostedtoolcache

USER runner

RUN set -eu; \
    mkdir -p /tmp/tools/python; \
    cd /tmp/tools; \
    fetch() { \
        curl -fsSL -o "$1" "$3"; \
        echo "$2  $1" | sha256sum -c -; \
    }; \
    install_tool() { \
        dir="$RUNNER_TOOL_CACHE/$1/$2/x64"; \
        fetch archive "$3" "$4"; \
        mkdir -p "$dir"; \
        tar -xf archive -C "$dir" --strip-components=1; \
        touch "$dir.complete"; \
    }; \
    install_tool node 22.24.0 d97f6cf3dcda8aac8401ffc168b0e6b6debb387a10816752e40e4bc88de33fa2 \
        https://nodejs.org/dist/v22.24.0/node-v22.24.0-linux-x64.tar.xz; \
    install_tool node 24.24.0 e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17 \
        https://nodejs.org/dist/v24.24.0/node-v24.24.0-linux-x64.tar.xz; \
    install_tool go 1.26.0 aac1b08a0fb0c4e0a7c1555beb7b59180b05dfc5a3d62e40e9de90cd42f88235 \
        https://go.dev/dl/go1.26.0.linux-amd64.tar.gz; \
    install_tool go 1.27.3 65efbc80fdc1fa2cd2631cad5b481777a68e8725f34e89f50fc6ac714e379b40 \
        https://go.dev/dl/go1.27.3.linux-amd64.tar.gz; \
    install_tool Java_Temurin-Hotspot_jdk 21.0.13-1.2 bb8a93f9ae6e7a693b2b721e85dbeff26ae1a77447985a8d7afcdd9c7cf6222e \
        https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jdk_x64_linux_hotspot_21.0.13.1_2.tar.gz; \
    fetch python.tgz dec61ed20cd3e71143f1642ef9966945dea8ae4f3e96b306205a710da4f2191a \
        https://github.com/actions/python-versions/releases/download/3.12.16-40260402378/python-3.12.16-linux-24.04-x64.tar.gz; \
    tar -xzf python.tgz -C python; \
    (cd python && bash ./setup.sh); \
    rm -rf /tmp/tools

ENV PATH=/opt/hostedtoolcache/node/22.24.0/x64/bin:/opt/hostedtoolcache/Python/3.12.16/x64/bin:${PATH}

RUN gcc --version >/dev/null \
    && gh --version >/dev/null \
    && java -version 2>/dev/null \
    && javac -version >/dev/null \
    && unzip -v >/dev/null \
    && xz --version >/dev/null \
    && [ "$(node --version)" = v22.24.0 ] \
    && [ "$(python3 --version)" = "Python 3.12.16" ] \
    && pulumi version \
    && test -x /usr/local/bin/pulumi-language-nodejs \
    && nomad version \
    && consul-template -version \
    && promtool --version \
    && amtool --version \
    && gitleaks version \
    && buildctl --version \
    && jq --version \
    && psql --version \
    && pkg-config --exists zlib \
    && fc-match "Noto Sans" \
    && test -w "$RUNNER_TOOL_CACHE" \
    && test -x /home/runner/config.sh -a -x /home/runner/run.sh
