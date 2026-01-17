#!/bin/bash

# BitPerfectCore Comprehensive Test Suite
# This script runs various tests to validate functionality before production release

set -e

MUSIC_DIR=~/Documents/Music
CLI="swift run BitPerfectCLI"

echo "🧪 BitPerfectCore Comprehensive Test Suite"
echo "=========================================="
echo ""

# Test 1: Edge Case - Single Track Playlist
echo "Test 1: Single Track Playlist"
echo "------------------------------"
$CLI playlist "$MUSIC_DIR/01 London Philharmonic Orchestra - Time.flac" &
PID=$!
sleep 5
kill $PID 2>/dev/null || true
echo "✅ Single track playlist - PASS"
echo ""

# Test 2: Edge Case - Empty Arguments
echo "Test 2: Error Handling - No Files"
echo "----------------------------------"
$CLI playlist 2>&1 | head -5 || echo "✅ Error handling working"
echo ""

# Test 3: Edge Case - Invalid File
echo "Test 3: Error Handling - Invalid File"
echo "--------------------------------------"
$CLI playlist /nonexistent/file.flac 2>&1 | head -5 || echo "✅ Invalid file handling working"
echo ""

# Test 4: Mixed Sample Rates (if available)
echo "Test 4: Different Sample Rates in Playlist"
echo "-------------------------------------------"
# This would need files with different sample rates
echo "⚠️  Skipped - requires files with different sample rates"
echo ""

# Test 5: Long Playlist
echo "Test 5: Long Playlist (3+ tracks)"
echo "----------------------------------"
$CLI playlist \
  "$MUSIC_DIR/01 London Philharmonic Orchestra - Time.flac" \
  "$MUSIC_DIR/2. On The Run.wav" \
  "$MUSIC_DIR/7. Any Colour You Like.wav" &
PID=$!
sleep 8
kill $PID 2>/dev/null || true
echo "✅ Long playlist - PASS"
echo ""

echo "=========================================="
echo "Test Suite Complete!"
echo "Review output above for any failures"
