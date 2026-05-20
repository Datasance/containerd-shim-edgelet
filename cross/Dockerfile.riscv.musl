ARG BASE_IMAGE
ARG CROSS_DEB_ARCH
FROM ${BASE_IMAGE}

ARG CROSS_DEB_ARCH
RUN dpkg --add-architecture ${CROSS_DEB_ARCH} && \
  apt-get -y update && \
  apt-get install -y --no-install-recommends \
    ca-certificates curl pkg-config protobuf-compiler \
    libseccomp-dev:${CROSS_DEB_ARCH} libssl-dev libclang-dev cmake && \
  rm -rf /var/lib/apt/lists/*

RUN protoc --version
