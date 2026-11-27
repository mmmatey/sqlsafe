# Test runner image: every tool sqlsafe can use, plus shellcheck.
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      bash ca-certificates curl gzip zstd gnupg python3 rclone shellcheck make \
      mariadb-client postgresql-client openssh-server openssh-client util-linux tzdata \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
