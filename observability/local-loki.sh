#!/usr/bin/env bash
# Loopback-only test instance. No AWS SDK, credentials or external storage.
set -eu
: "${LOKI_DATA_DIR:?Choose a private persistent directory}"
umask 077
mkdir -p "$LOKI_DATA_DIR"
cd "$(dirname "$0")"
sed -e 's/object_store: s3/object_store: filesystem/' -e '/^  aws:$/,/^    region:/c\
  filesystem:\
    directory: ${LOKI_DATA_DIR}/chunks
' loki.yaml > "$LOKI_DATA_DIR/local.yaml"
exec "${LOKI_BIN:-loki}" -config.expand-env -config.file="$LOKI_DATA_DIR/local.yaml" "$@"
