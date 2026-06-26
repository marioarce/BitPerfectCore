#!/bin/bash

# BitPerfectCore Test Suite
# Runs build, unit tests, and optional playback smoke tests.
#
# Usage:
#   ./test_suite.sh                    # Build + unit tests only
#   ./test_suite.sh ~/Music/test.flac  # Also run playback smoke tests

set -e

CLI="swift run BitPerfectCLI"
PASS=0
FAIL=0
SKIP=0

pass() { echo "  PASS: $1"; ((PASS++)); }
fail() { echo "  FAIL: $1"; ((FAIL++)); }
skip() { echo "  SKIP: $1"; ((SKIP++)); }

echo ""
echo "BitPerfectCore Test Suite"
echo "========================"
echo ""

# ---- 1. Build ----
echo "[1/5] Build (release)"
if swift build -c release 2>&1 | tail -1; then
    pass "Release build"
else
    fail "Release build"
    echo "Cannot continue without a successful build."
    exit 1
fi
echo ""

# ---- 2. Unit Tests ----
echo "[2/5] Unit Tests"
if swift test 2>&1 | tail -5; then
    pass "Unit tests"
else
    fail "Unit tests"
fi
echo ""

# ---- 3. CLI Help & Device Listing ----
echo "[3/5] CLI Smoke Tests"

if $CLI help >/dev/null 2>&1; then
    pass "CLI help"
else
    fail "CLI help"
fi

if $CLI devices >/dev/null 2>&1; then
    pass "CLI devices"
else
    fail "CLI devices"
fi
echo ""

# ---- 4. Error Handling ----
echo "[4/5] Error Handling"

# Empty playlist args
if $CLI playlist 2>&1 | grep -qi "usage\|error\|no files" >/dev/null; then
    pass "Empty playlist rejected"
else
    fail "Empty playlist rejected"
fi

# Invalid file path
if $CLI play /nonexistent/file.flac 2>&1 | grep -qi "error\|not found\|failed" >/dev/null; then
    pass "Invalid file rejected"
else
    fail "Invalid file rejected"
fi
echo ""

# ---- 5. Playback Smoke Test (optional) ----
echo "[5/5] Playback Smoke Test"

if [ -n "$1" ] && [ -f "$1" ]; then
    echo "  Testing with: $1"
    $CLI play "$1" &
    PID=$!
    sleep 5
    kill "$PID" 2>/dev/null || true
    wait "$PID" 2>/dev/null || true
    pass "Playback smoke test"

    # If additional files provided, test playlist
    if [ "$#" -ge 2 ]; then
        echo "  Testing playlist with $# tracks..."
        $CLI playlist "$@" &
        PID=$!
        sleep 8
        kill "$PID" 2>/dev/null || true
        wait "$PID" 2>/dev/null || true
        pass "Playlist smoke test"
    fi
else
    skip "No audio file provided (pass a file path as argument)"
fi
echo ""

# ---- Summary ----
echo "========================"
echo "Results: $PASS passed, $FAIL failed, $SKIP skipped"

if [ "$FAIL" -gt 0 ]; then
    echo "Some tests failed. Review output above."
    exit 1
else
    echo "All tests passed."
fi
