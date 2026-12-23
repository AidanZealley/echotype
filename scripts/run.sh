#!/usr/bin/env bash
# Builds, signs and (re)launches the development bundle at .build/EchoType.app.
# Arguments are passed to the app.
set -euo pipefail

exec "$(dirname "$0")/deploy.sh" debug .build/EchoType.app "$@"
