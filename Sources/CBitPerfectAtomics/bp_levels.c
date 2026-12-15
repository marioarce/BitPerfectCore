#include "bp_levels.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

/// Sample layouts read by a tight loop instead of one sample at a time.
typedef enum {
    FAST_NONE = 0,
    FAST_S16,
    FAST_S32,
    FAST_F32
} fast_layout;

struct bp_level_meter {
    fast_layout fast;
    /// For the fast integer layouts: 1 / full scale.
    double scale;
    uint32_t channels;
    uint32_t bytes_per_sample;
    uint32_t valid_bits;
    bp_sample_kind kind;
    bool big_endian;
    bool aligned_high;
    uint32_t block_frames;
    uint32_t slots;
    /// Each slot: the block number in the high 32 bits (plus one, so 0 means empty),
    /// the left level in the next 16 and the right level in the low 16.
    _Atomic uint64_t *table;

    // Decoder side only
    int64_t next_frame;
    int64_t block;
    uint32_t block_filled;
    double sum_left;
    double sum_right;
};

bp_level_meter *bp_level_meter_create(uint32_t channels,
                                      uint32_t bytes_per_sample,
                                      uint32_t valid_bits,
                                      bp_sample_kind kind,
                                      bool big_endian,
                                      bool aligned_high,
                                      uint32_t block_frames,
                                      uint32_t slots) {
    if (channels == 0 || block_frames == 0 || slots == 0) {
        return NULL;
    }
    switch (kind) {
    case BP_SAMPLES_SIGNED_INT:
        if (bytes_per_sample < 1 || bytes_per_sample > 4) return NULL;
        break;
    case BP_SAMPLES_UNSIGNED_INT:
        if (bytes_per_sample != 1) return NULL;
        break;
    case BP_SAMPLES_FLOAT:
        if (bytes_per_sample != 4 && bytes_per_sample != 8) return NULL;
        break;
    default:
        return NULL;
    }
    if (valid_bits == 0 || valid_bits > bytes_per_sample * 8) {
        valid_bits = bytes_per_sample * 8;
    }

    bp_level_meter *meter = calloc(1, sizeof(bp_level_meter));
    if (meter == NULL) {
        return NULL;
    }
    meter->table = calloc(slots, sizeof(_Atomic uint64_t));
    if (meter->table == NULL) {
        free(meter);
        return NULL;
    }
    for (uint32_t i = 0; i < slots; i++) {
        atomic_init(&meter->table[i], 0);
    }
    meter->channels = channels;
    meter->bytes_per_sample = bytes_per_sample;
    meter->valid_bits = valid_bits;
    meter->kind = kind;
    meter->big_endian = big_endian;
    meter->aligned_high = aligned_high;
    meter->block_frames = block_frames;
    meter->slots = slots;
    meter->next_frame = -1;

    // Most decoded audio is little-endian 16 or 32-bit integers or 32-bit floats
    meter->fast = FAST_NONE;
#if defined(__LITTLE_ENDIAN__) || (defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__)
    if (!big_endian) {
        uint32_t container_bits = bytes_per_sample * 8;
        uint32_t scale_bits = (!aligned_high && valid_bits < container_bits) ? valid_bits : container_bits;
        if (kind == BP_SAMPLES_SIGNED_INT && bytes_per_sample == 2) {
            meter->fast = FAST_S16;
            meter->scale = 1.0 / (double)((int64_t)1 << (scale_bits - 1));
        } else if (kind == BP_SAMPLES_SIGNED_INT && bytes_per_sample == 4) {
            meter->fast = FAST_S32;
            meter->scale = 1.0 / (double)((int64_t)1 << (scale_bits - 1));
        } else if (kind == BP_SAMPLES_FLOAT && bytes_per_sample == 4) {
            meter->fast = FAST_F32;
            meter->scale = 1.0;
        }
    }
#endif
    return meter;
}

void bp_level_meter_destroy(bp_level_meter *meter) {
    if (meter == NULL) {
        return;
    }
    free((void *)meter->table);
    free(meter);
}

/// One sample as -1...1 (its magnitude is all that is used).
static float sample_at(const bp_level_meter *meter, const uint8_t *p) {
    uint32_t n = meter->bytes_per_sample;
    if (meter->kind == BP_SAMPLES_FLOAT) {
        uint8_t bytes[8];
        if (meter->big_endian) {
            for (uint32_t i = 0; i < n; i++) bytes[i] = p[n - 1 - i];
        } else {
            memcpy(bytes, p, n);
        }
        if (n == 4) {
            float f;
            memcpy(&f, bytes, 4);
            return f;
        }
        double d;
        memcpy(&d, bytes, 8);
        return (float)d;
    }
    // Integer: assembled most significant byte first, as an unsigned value
    uint32_t raw = 0;
    for (uint32_t i = 0; i < n; i++) {
        uint8_t byte = meter->big_endian ? p[i] : p[n - 1 - i];
        raw = (raw << 8) | byte;
    }
    uint32_t container_bits = n * 8;
    if (meter->kind == BP_SAMPLES_UNSIGNED_INT) {
        return ((float)raw - 128.0f) / 128.0f;
    }
    // Sign-extend from the container, then scale by the bits that carry the sample
    int32_t value = (int32_t)(raw << (32 - container_bits));
    value >>= (32 - container_bits);
    double full_scale = (double)((int64_t)1 << (container_bits - 1));
    if (!meter->aligned_high && meter->valid_bits < container_bits) {
        full_scale = (double)((int64_t)1 << (meter->valid_bits - 1));
    }
    return (float)((double)value / full_scale);
}

static uint16_t to_level(float level) {
    if (!(level > 0.0f)) return 0;          // also NaN
    if (level >= 1.0f) return 65535;
    return (uint16_t)lrintf(level * 65535.0f);
}

static void store_block(bp_level_meter *meter) {
    if (meter->block < 0 || meter->block >= 0xFFFFFFFFLL || meter->block_filled == 0) {
        return;
    }
    // RMS: how loud the block sounds, which moves with the music far more than its
    // peak, which most recordings keep near full scale
    float rms_left = (float)sqrt(meter->sum_left / meter->block_filled);
    float rms_right = (float)sqrt(meter->sum_right / meter->block_filled);
    uint64_t packed = ((uint64_t)(meter->block + 1) << 32)
        | ((uint64_t)to_level(rms_left) << 16)
        | (uint64_t)to_level(rms_right);
    atomic_store_explicit(&meter->table[meter->block % meter->slots], packed, memory_order_release);
}

/// Adds the squares of `frames` frames of the left and right channels to the sums.
/// Mono counts as both.
static void accumulate(const bp_level_meter *meter, const uint8_t *p, size_t frames,
                       double *sum_left, double *sum_right) {
    uint32_t channels = meter->channels;
    size_t right_offset = channels >= 2 ? 1 : 0;
    double left = 0, right = 0;
    switch (meter->fast) {
    case FAST_S16: {
        const int16_t *s = (const int16_t *)(const void *)p;
        for (size_t i = 0; i < frames; i++, s += channels) {
            double l = (double)s[0], r = (double)s[right_offset];
            left += l * l;
            right += r * r;
        }
        double scale2 = meter->scale * meter->scale;
        *sum_left += left * scale2;
        *sum_right += right * scale2;
        return;
    }
    case FAST_S32: {
        const int32_t *s = (const int32_t *)(const void *)p;
        for (size_t i = 0; i < frames; i++, s += channels) {
            double l = (double)s[0], r = (double)s[right_offset];
            left += l * l;
            right += r * r;
        }
        double scale2 = meter->scale * meter->scale;
        *sum_left += left * scale2;
        *sum_right += right * scale2;
        return;
    }
    case FAST_F32: {
        const float *s = (const float *)(const void *)p;
        for (size_t i = 0; i < frames; i++, s += channels) {
            double l = (double)s[0], r = (double)s[right_offset];
            left += l * l;
            right += r * r;
        }
        *sum_left += left;
        *sum_right += right;
        return;
    }
    case FAST_NONE:
    default:
        break;
    }
    size_t frame_bytes = (size_t)meter->bytes_per_sample * channels;
    for (size_t i = 0; i < frames; i++, p += frame_bytes) {
        double l = sample_at(meter, p);
        double r = channels >= 2 ? sample_at(meter, p + meter->bytes_per_sample) : l;
        left += l * l;
        right += r * r;
    }
    *sum_left += left;
    *sum_right += right;
}

void bp_level_meter_measure(bp_level_meter *meter, const void *samples, size_t frames, int64_t start_frame) {
    if (meter == NULL || samples == NULL || frames == 0 || start_frame < 0) {
        return;
    }
    if (start_frame != meter->next_frame) {
        // A seek: what was gathered belongs elsewhere
        meter->block = start_frame / meter->block_frames;
        meter->block_filled = 0;
        meter->sum_left = 0;
        meter->sum_right = 0;
    }
    const uint8_t *p = samples;
    size_t frame_bytes = (size_t)meter->bytes_per_sample * meter->channels;
    size_t done = 0;
    // Block by block: a tight loop up to each block's end, then the block is stored
    while (done < frames) {
        int64_t position = start_frame + (int64_t)done;
        size_t to_block_end = meter->block_frames - (size_t)(position % meter->block_frames);
        size_t count = frames - done < to_block_end ? frames - done : to_block_end;
        accumulate(meter, p, count, &meter->sum_left, &meter->sum_right);
        p += count * frame_bytes;
        done += count;
        meter->block_filled += (uint32_t)count;
        if ((position + (int64_t)count) % meter->block_frames == 0) {
            store_block(meter);
            meter->block += 1;
            meter->block_filled = 0;
            meter->sum_left = 0;
            meter->sum_right = 0;
        }
    }
    meter->next_frame = start_frame + (int64_t)frames;
}

bool bp_level_meter_read(bp_level_meter *meter, int64_t frame, float *left, float *right) {
    if (meter == NULL || frame < 0) {
        return false;
    }
    int64_t block = frame / meter->block_frames;
    if (block >= 0xFFFFFFFFLL) {
        return false;
    }
    uint64_t packed = atomic_load_explicit(&meter->table[block % meter->slots], memory_order_acquire);
    if ((packed >> 32) != (uint64_t)(block + 1)) {
        return false;
    }
    if (left) *left = (float)((packed >> 16) & 0xFFFF) / 65535.0f;
    if (right) *right = (float)(packed & 0xFFFF) / 65535.0f;
    return true;
}
