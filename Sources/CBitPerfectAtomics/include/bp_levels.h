#ifndef BP_LEVELS_H
#define BP_LEVELS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The left and right levels of decoded audio, kept by stream frame so the app can show
/// the levels of what is being heard, not of what the decoder is reading ahead.
///
/// The decoder thread measures each block of `block_frames` frames (the RMS level of
/// each channel) as it decodes, and stores it in a table of recent blocks. Any other thread
/// reads the block of a given frame. Each block is one 64-bit atomic (its number and
/// both levels), so a reader never sees half of a write and nobody waits. The render
/// callback is not involved.
typedef struct bp_level_meter bp_level_meter;

/// How the samples are stored.
typedef enum {
    BP_SAMPLES_SIGNED_INT = 0,
    /// 8-bit WAV.
    BP_SAMPLES_UNSIGNED_INT = 1,
    BP_SAMPLES_FLOAT = 2
} bp_sample_kind;

/// Creates a meter for packed, interleaved samples of `bytes_per_sample` bytes each, of
/// which `valid_bits` carry the sample (the rest is padding, on the low side when
/// `aligned_high`). Returns NULL for a layout it cannot read or when out of memory.
/// `slots` blocks are kept; it must cover the decoder's read-ahead.
bp_level_meter *bp_level_meter_create(uint32_t channels,
                                      uint32_t bytes_per_sample,
                                      uint32_t valid_bits,
                                      bp_sample_kind kind,
                                      bool big_endian,
                                      bool aligned_high,
                                      uint32_t block_frames,
                                      uint32_t slots);
void bp_level_meter_destroy(bp_level_meter *meter);

/// Decoder side: measures `frames` frames that start at stream frame `start_frame`.
/// Frames must arrive in order; after a jump (a seek) the partial block is dropped.
void bp_level_meter_measure(bp_level_meter *meter, const void *samples, size_t frames, int64_t start_frame);

/// Any thread: the RMS levels (0...1) of the block holding stream frame `frame`.
/// Returns false when that block was not measured or was already replaced.
bool bp_level_meter_read(bp_level_meter *meter, int64_t frame, float *left, float *right);

#ifdef __cplusplus
}
#endif

#endif
