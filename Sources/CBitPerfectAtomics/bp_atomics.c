#include "bp_atomics.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct bp_ring_buffer {
    uint8_t *data;
    size_t capacity;
    /// Total bytes ever written. Only the writer stores it.
    _Atomic size_t written;
    /// Total bytes ever read. Only the reader stores it.
    _Atomic size_t read;
};

bp_ring_buffer *bp_ring_buffer_create(size_t capacity) {
    if (capacity == 0) {
        return NULL;
    }
    bp_ring_buffer *ring = malloc(sizeof(bp_ring_buffer));
    if (ring == NULL) {
        return NULL;
    }
    ring->data = malloc(capacity);
    if (ring->data == NULL) {
        free(ring);
        return NULL;
    }
    memset(ring->data, 0, capacity);
    ring->capacity = capacity;
    atomic_init(&ring->written, 0);
    atomic_init(&ring->read, 0);
    return ring;
}

void bp_ring_buffer_destroy(bp_ring_buffer *ring) {
    if (ring == NULL) {
        return;
    }
    free(ring->data);
    free(ring);
}

size_t bp_ring_buffer_capacity(bp_ring_buffer *ring) {
    return ring->capacity;
}

size_t bp_ring_buffer_readable(bp_ring_buffer *ring) {
    size_t written = atomic_load_explicit(&ring->written, memory_order_acquire);
    size_t read = atomic_load_explicit(&ring->read, memory_order_acquire);
    return written - read;
}

size_t bp_ring_buffer_writable(bp_ring_buffer *ring) {
    return ring->capacity - bp_ring_buffer_readable(ring);
}

size_t bp_ring_buffer_write(bp_ring_buffer *ring, const void *source, size_t bytes) {
    size_t written = atomic_load_explicit(&ring->written, memory_order_relaxed);
    size_t read = atomic_load_explicit(&ring->read, memory_order_acquire);
    size_t space = ring->capacity - (written - read);
    size_t count = bytes < space ? bytes : space;
    if (count == 0) {
        return 0;
    }

    size_t start = written % ring->capacity;
    size_t first = ring->capacity - start;
    if (first > count) {
        first = count;
    }
    memcpy(ring->data + start, source, first);
    if (count > first) {
        memcpy(ring->data, (const uint8_t *)source + first, count - first);
    }

    atomic_store_explicit(&ring->written, written + count, memory_order_release);
    return count;
}

size_t bp_ring_buffer_read(bp_ring_buffer *ring, void *destination, size_t bytes) {
    size_t read = atomic_load_explicit(&ring->read, memory_order_relaxed);
    size_t written = atomic_load_explicit(&ring->written, memory_order_acquire);
    size_t available = written - read;
    size_t count = bytes < available ? bytes : available;
    if (count == 0) {
        return 0;
    }

    size_t start = read % ring->capacity;
    size_t first = ring->capacity - start;
    if (first > count) {
        first = count;
    }
    memcpy(destination, ring->data + start, first);
    if (count > first) {
        memcpy((uint8_t *)destination + first, ring->data, count - first);
    }

    atomic_store_explicit(&ring->read, read + count, memory_order_release);
    return count;
}

void bp_ring_buffer_reset(bp_ring_buffer *ring) {
    atomic_store_explicit(&ring->written, 0, memory_order_release);
    atomic_store_explicit(&ring->read, 0, memory_order_release);
}

struct bp_atomic_int64 {
    _Atomic int64_t value;
};

bp_atomic_int64 *bp_atomic_int64_create(int64_t value) {
    bp_atomic_int64 *atomic = malloc(sizeof(bp_atomic_int64));
    if (atomic == NULL) {
        return NULL;
    }
    atomic_init(&atomic->value, value);
    return atomic;
}

void bp_atomic_int64_destroy(bp_atomic_int64 *atomic) {
    free(atomic);
}

int64_t bp_atomic_int64_load(bp_atomic_int64 *atomic) {
    return atomic_load_explicit(&atomic->value, memory_order_acquire);
}

void bp_atomic_int64_store(bp_atomic_int64 *atomic, int64_t value) {
    atomic_store_explicit(&atomic->value, value, memory_order_release);
}

int64_t bp_atomic_int64_add(bp_atomic_int64 *atomic, int64_t delta) {
    return atomic_fetch_add_explicit(&atomic->value, delta, memory_order_acq_rel) + delta;
}
