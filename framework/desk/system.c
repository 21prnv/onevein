// Hands out jobs that take time. See `system.h`.
#include "system.h"
#include <stdlib.h>
#include <string.h>

bool pile(Pile *p, const void *piece, size_t size) {
    if (p->size + size > p->room) {
        size_t room = (p->size + size) * 2;
        uint8_t *bytes = realloc(p->bytes, room);
        if (!bytes) return false;
        p->bytes = bytes;
        p->room = room;
    }
    if (size) memcpy(p->bytes + p->size, piece, size);
    p->size += size;
    return true;
}

const char *next_word(const Job *j, const char *word) {
    const char *next = word + strlen(word) + 1;
    return next < j->words + j->length ? next : NULL;
}

static void forget(Job *j) {
    free(j->words);
    free(j->body);
    free(j->headers.bytes);
    free(j->out.bytes);
    free(j);
}

static void work(Job *j) {
    if (j->what == FETCH) fetch(j);
    if (j->what == DARK) dark(j);
    if (j->what == OPEN) open_link(j);
    if (j->what == PICK) pick(j);
    __atomic_store_n(&j->done, 1, __ATOMIC_RELEASE);
}

/// Starts a job and returns it, or 0 if there is no memory for it.
uint64_t onevein_begin(uint32_t what, const uint8_t *words, size_t length, const uint8_t *body, size_t size) {
    Job *j = calloc(1, sizeof *j);
    if (!j) return 0;
    *j = (Job){ .what = what, .words = malloc(length + 1), .length = length, .body = malloc(size + 1), .size = size };
    if (!j->words || !j->body) { forget(j); return 0; }
    if (length) memcpy(j->words, words, length);
    // Whatever comes in, the last word ends.
    j->words[length] = 0;
    if (size) memcpy(j->body, body, size);
    if (!start(work, j)) { forget(j); return 0; }
    return (uint64_t)(uintptr_t)j;
}

typedef struct { uint32_t status, why; uint64_t headers, size; } Reply;

/// Whether a job is done. Then `reply` says what came out and how much room `onevein_take` needs.
uint32_t onevein_done(uint64_t job, Reply *reply) {
    const Job *j = (const Job *)(uintptr_t)job;
    if (!__atomic_load_n(&j->done, __ATOMIC_ACQUIRE)) return 0;
    *reply = (Reply){ j->status, j->why, j->headers.size, j->out.size };
    return 1;
}

/// Writes the headers and then the rest of what came out, and forgets the job.
void onevein_take(uint64_t job, uint8_t *out, size_t room) {
    Job *j = (Job *)(uintptr_t)job;
    if (j->headers.size + j->out.size <= room) {
        if (j->headers.size) memcpy(out, j->headers.bytes, j->headers.size);
        if (j->out.size) memcpy(out + j->headers.size, j->out.bytes, j->out.size);
    }
    forget(j);
}

// In Blood's `ui`. Any thread may call it.
uint64_t blood_ui_post_event(uint64_t host, uint64_t kind, uint64_t mods, int64_t a, int64_t b);

/// Wakes the window, so that it looks for messages.
void onevein_wake(uint64_t window) {
    enum { TICK = 1 };
    blood_ui_post_event(window, TICK, 0, 0, 0);
}

/// Ends the app, whatever its threads are doing.
void onevein_quit(uint32_t code) { _Exit((int)code); }
