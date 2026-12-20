FROM ghcr.io/actions/actions-runner@sha256:e5496277be5d09bc968b3d64911b74e219ac4a3f2edce956a3ecf9271bea1ef4

USER root

RUN apt-get update \
    && apt-get install -y --no-install-recommends gcc libc6-dev openjdk-17-jdk-headless unzip xz-utils python3 \
    && rm -rf /var/lib/apt/lists/*

ARG GH_VERSION=2.103.3
ARG GH_SHA256=e3bafef96328d1a67de3a968bdfe1cc2ffd58cf6aba8b5e201356897ed06bb3d
RUN curl -fsSL -o /tmp/gh.deb "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_amd64.deb" \
    && echo "${GH_SHA256}  /tmp/gh.deb" | sha256sum -c - \
    && apt-get update \
    && apt-get install -y --no-install-recommends /tmp/gh.deb \
    && rm -rf /tmp/gh.deb /var/lib/apt/lists/*

USER runner

RUN gcc --version >/dev/null \
    && gh --version >/dev/null \
    && java -version 2>/dev/null \
    && javac -version >/dev/null \
    && unzip -v >/dev/null \
    && xz --version >/dev/null \
    && python3 --version >/dev/null \
    && test -x /home/runner/config.sh -a -x /home/runner/run.sh
