ARG BASE_IMAGE
FROM ${BASE_IMAGE}

RUN apt-get -y update && \
  apt-get install -y pkg-config libclang-dev unzip curl && \
  PROTOC_ARCH=$(uname -m) && \
  if [ "$PROTOC_ARCH" = "x86_64" ]; then PROTOC_ARCH="x86_64"; elif [ "$PROTOC_ARCH" = "aarch64" ]; then PROTOC_ARCH="aarch_64"; fi && \
  curl -sSLo /tmp/protoc.zip "https://github.com/protocolbuffers/protobuf/releases/download/v25.1/protoc-25.1-linux-${PROTOC_ARCH}.zip" && \
  unzip -o /tmp/protoc.zip -d /usr/local bin/protoc 'include/*' && \
  rm /tmp/protoc.zip
