#!/usr/bin/env bash
# Preferred UI validation entrypoint: always headless.
set -euo pipefail
exec bash "$(dirname "${BASH_SOURCE[0]}")/check-ui-library-headless.sh" "$@"
