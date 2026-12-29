// What an app needs from Linux and Windows that Blood does not have. All of it takes time, so each job gets a thread
// of its own. `system.c` hands the jobs out, and `linux.c` and `windows.c` each know how to do them.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// How long a server may stay silent, in seconds. The other platforms use the same time.
#define PATIENCE 30

/// The jobs. `System` in `work.blood` has the same numbers.
enum { FETCH = 1, DARK = 2, OPEN = 3, PICK = 4 };

/// Why no answer came. `REASONS` in `work.blood` has a word for each.
enum { UNKNOWN = 0, OFFLINE = 1, SLOW = 2 };

/// Bytes that arrive in pieces.
typedef struct { uint8_t *bytes; size_t size, room; } Pile;
bool pile(Pile *p, const void *piece, size_t size);

typedef struct {
    uint32_t what;
    /// Texts that each end in a zero. `count` of them.
    char *words;
    size_t length;
    uint8_t *body;
    size_t size;
    /// What came out: for a request the status and headers of the answer, and for each job what `system.c` says.
    uint32_t status, why;
    Pile headers, out;
    uint32_t done;
} Job;

/// The text after `word`, or null after the last one.
const char *next_word(const Job *j, const char *word);

// These are in `linux.c` and `windows.c`.

/// Sends a request. The words are the method, the address, and then headers such as "Accept: text/html".
void fetch(Job *j);
/// Sets `status` to 1 if the user wants dark windows.
void dark(Job *j);
/// Opens the link in the words outside of the app.
void open_link(Job *j);
/// Lets the user pick a picture. Its path goes to `out`, which stays empty if they changed their mind. `status` is 0
/// if this computer has nothing to ask them with.
void pick(Job *j);
/// Runs `work` in a thread of its own.
bool start(void (*work)(Job *), Job *j);
