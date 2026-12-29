#!/usr/bin/env bash
set -euo pipefail

case "${UPLOAD:?}" in
  false)
    python3 scripts/test_testflight_build_number.py
    ;;
  true)
    python3 scripts/testflight-build-number.py > "${TESTFLIGHT_TEMP:?}/build-number"
    ;;
  *) echo "::error::Invalid UPLOAD value" >&2; exit 1 ;;
esac
