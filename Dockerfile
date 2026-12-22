# -----------------------------------------------------------------------------
# Integration image.
#
# Gladys sandbox constraints ("the sandbox is the defense"):
#   - rootfs mounted READ-ONLY -> never write outside /data
#   - a single writable volume: /data
#   - runs as a non-root user
#   - multi-arch image (linux/amd64 + linux/arm64), see the CI workflow
# -----------------------------------------------------------------------------

FROM node:24-alpine

# dumb-init: handles signals (SIGTERM) correctly for a graceful shutdown.
# libstdc++: the AirSend Web Service binary below links against it.
RUN apk add --no-cache dumb-init libstdc++

# -----------------------------------------------------------------------------
# The AirSend Web Service, bundled.
#
# It is the HTTP server that speaks the box's protocol on the LAN; Devmel ships
# it as a tarball of per-architecture binaries and its own Home Assistant add-on
# installs it exactly like this. Shipping it here is what lets the integration
# serve the local channel on 127.0.0.1:33863 with nothing to install next to
# Gladys (see src/devmel/service.js, which runs and supervises it).
#
# It is taken from our own 3.3.1 image, pinned by digest, and no longer from
# https://devmel.com/dl/AirSendWebService.tgz: Devmel replaced that file in
# December 2026, under the same name, with a build started differently (a
# `--foreground` option, no more daemon messages), while service.js relies on
# the launcher forking and exiting. The new file is genuine (GPG key of
# apps@devmel.com, 1037C4CDEBE3F8D90797B6EEA4E0B5C4E04577D8, which also signed
# this one): moving to it is deliberate, with service.js tested against it.
#
# Do not delete the 3.3.1 image from ghcr.io: the build would fail.
#
# The image carries the binary of its own architecture only. The build FAILS if
# it is missing or is not the expected one: better a red build than an image
# whose local channel silently cannot work.
# -----------------------------------------------------------------------------
ARG TARGETARCH
COPY --from=ghcr.io/prohand/gladys-devmel:3.3.1@sha256:265206d9965bb7ac88212207325a52dd21ff04cb3a46107aea49136d113fe867 /opt/airsend /opt/airsend
RUN set -eux; \
    case "$TARGETARCH" in \
      amd64) arch="x86_64"; sha256="89460cf451d62a42427122d7b200433c356d4d66750dfc5aeeac70934e65a2ee" ;; \
      arm64) arch="arm64"; sha256="c775335aca35a24df187d0f1864cc517e6a026d0918d7b2c944fea4f816940d5" ;; \
      *)     echo "No AirSendWebService binary for $TARGETARCH"; exit 1 ;; \
    esac; \
    echo "$sha256  /opt/airsend/bin/unix/$arch/AirSendWebService" | sha256sum -c -; \
    test -x "/opt/airsend/bin/unix/$arch/AirSendWebService"

WORKDIR /app

# Install the PROD dependencies first (better build cache).
COPY package.json package-lock.json* ./
RUN npm ci --omit=dev && npm cache clean --force

# Then the integration code.
COPY index.js ./
COPY src ./src
COPY gladys-assistant-integration.json ./

# The only writable location allowed at runtime. The AirSend Web Service runs
# with it as its working directory: it drops its pid file where it starts, and
# everything else is read-only.
ENV NODE_ENV=production
RUN mkdir -p /data && chown node:node /data
VOLUME ["/data"]

# Run as an unprivileged user (already present in the node image).
USER node

ENTRYPOINT ["dumb-init", "--"]
CMD ["node", "index.js"]
