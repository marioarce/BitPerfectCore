#ifndef BP_ATOMICS_H
#define BP_ATOMICS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// A single-producer, single-consumer byte ring buffer.
///
/// One thread writes and one other thread reads, with no lock: the read and write
/// positions are C11 atomics, so the reader can be a real-time audio thread.
/// `bp_ring_buffer_reset` is the only call that needs both sides to be idle.
typedef struct bp_ring_buffer bp_ring_buffer;

/// Creates a ring buffer of `capacity` bytes, with its memory already touched so the
/// reader does not page-fault. Returns NULL when the memory cannot be allocated.
bp_ring_buffer *bp_ring_buffer_create(size_t capacity);
void bp_ring_buffer_destroy(bp_ring_buffer *ring);

size_t bp_ring_buffer_capacity(bp_ring_buffer *ring);
/// Bytes the reader can read now.
size_t bp_ring_buffer_readable(bp_ring_buffer *ring);
/// Bytes the writer can write now.
size_t bp_ring_buffer_writable(bp_ring_buffer *ring);

/// Writer side: copies up to `bytes` bytes in and returns how many were written.
size_t bp_ring_buffer_write(bp_ring_buffer *ring, const void *source, size_t bytes);
/// Reader side: copies up to `bytes` bytes out and returns how many were read.
size_t bp_ring_buffer_read(bp_ring_buffer *ring, void *destination, size_t bytes);
/// Empties the buffer. Only call it while neither side is reading or writing.
void bp_ring_buffer_reset(bp_ring_buffer *ring);

/// A 64-bit integer shared between threads without a lock.
typedef struct bp_atomic_int64 bp_atomic_int64;

bp_atomic_int64 *bp_atomic_int64_create(int64_t value);
void bp_atomic_int64_destroy(bp_atomic_int64 *atomic);
int64_t bp_atomic_int64_load(bp_atomic_int64 *atomic);
void bp_atomic_int64_store(bp_atomic_int64 *atomic, int64_t value);
/// Adds `delta` and returns the new value.
int64_t bp_atomic_int64_add(bp_atomic_int64 *atomic, int64_t delta);

#ifdef __cplusplus
}
#endif

#endif
