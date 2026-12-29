// Linux. Requests go through libcurl, which is loaded when the app first needs it. For the rest there are programs
// that every desktop has.
#define _GNU_SOURCE
#include "system.h"
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

// The few names of libcurl that this file uses. Their numbers never change, so building needs no files of libcurl.
enum {
    CONNECTTIMEOUT = 78, FOLLOWLOCATION = 52, LOW_SPEED_LIMIT = 19, LOW_SPEED_TIME = 20, MAXREDIRS = 68, NOBODY = 44,
    NOSIGNAL = 99, POST = 47, PROTOCOLS = 181, REDIR_PROTOCOLS = 182,
    WRITEDATA = 10001, URL = 10002, POSTFIELDS = 10015, USERAGENT = 10018, HTTPHEADER = 10023, HEADERDATA = 10029,
    CUSTOMREQUEST = 10036, ACCEPT_ENCODING = 10102,
    WRITEFUNCTION = 20011, HEADERFUNCTION = 20079,
    POSTFIELDSIZE_LARGE = 30120,
    RESPONSE_CODE = 0x200002,
    HTTPS = 2, HTTP_AND_HTTPS = 3, TIMED_OUT = 28,
};

static struct {
    bool ready;
    int (*start)(long);
    void *(*open)(void);
    int (*set)(void *, int, ...);
    int (*run)(void *);
    int (*about)(void *, int, ...);
    void (*close)(void *);
    void *(*add)(void *, const char *);
    void (*drop)(void *);
    const char *(*say)(int);
} curl;

static void load(void) {
    const char *names[] = { "libcurl.so.4", "libcurl-gnutls.so.4", "libcurl.so" };
    void *all = NULL;
    for (size_t i = 0; !all && i < sizeof names / sizeof *names; i++) all = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    if (!all) { fputs("OneVein: requests need libcurl, and it is not on this computer\n", stderr); return; }
    *(void **)&curl.start = dlsym(all, "curl_global_init");
    *(void **)&curl.open = dlsym(all, "curl_easy_init");
    *(void **)&curl.set = dlsym(all, "curl_easy_setopt");
    *(void **)&curl.run = dlsym(all, "curl_easy_perform");
    *(void **)&curl.about = dlsym(all, "curl_easy_getinfo");
    *(void **)&curl.close = dlsym(all, "curl_easy_cleanup");
    *(void **)&curl.add = dlsym(all, "curl_slist_append");
    *(void **)&curl.drop = dlsym(all, "curl_slist_free_all");
    *(void **)&curl.say = dlsym(all, "curl_easy_strerror");
    curl.ready = curl.start && curl.open && curl.set && curl.run && curl.about && curl.close && curl.add && curl.drop && curl.say
        && curl.start(3) == 0;
}

static size_t body(const char *piece, size_t one, size_t many, void *on) {
    return pile(on, piece, one * many) ? one * many : 0;
}

/// The headers of the last answer. A server that sends the app on to another address answers more than once.
static size_t header(const char *line, size_t one, size_t many, void *on) {
    if (one * many > 5 && !memcmp(line, "HTTP/", 5)) ((Pile *)on)->size = 0;
    return body(line, one, many, on);
}

/// Whether there is no way out to the internet. Nothing is sent for this.
static bool offline(void) {
    int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (s < 0) return false;
    struct sockaddr_in to = { .sin_family = AF_INET, .sin_port = htons(53), .sin_addr.s_addr = htonl(0x08080808) };
    bool no = connect(s, (struct sockaddr *)&to, sizeof to) != 0 && errno == ENETUNREACH;
    close(s);
    return no;
}

void fetch(Job *j) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, load);
    const char *method = j->words, *url = next_word(j, method);
    void *line = curl.ready && url ? curl.open() : NULL;
    if (!line) return;
    void *headers = NULL;
    for (const char *h = next_word(j, url); h; h = next_word(j, h)) headers = curl.add(headers, h);
    // Without this, a large body first asks the server whether it may come.
    headers = curl.add(headers, "Expect:");

    curl.set(line, URL, url);
    curl.set(line, PROTOCOLS, (long)HTTP_AND_HTTPS);
    // A server may send the app on to another address, but not to one that others can read along with.
    curl.set(line, REDIR_PROTOCOLS, strncasecmp(url, "https:", 6) ? (long)HTTP_AND_HTTPS : (long)HTTPS);
    curl.set(line, FOLLOWLOCATION, 1L);
    curl.set(line, MAXREDIRS, 20L);
    curl.set(line, NOSIGNAL, 1L);
    curl.set(line, CONNECTTIMEOUT, (long)PATIENCE);
    curl.set(line, LOW_SPEED_LIMIT, 1L);
    curl.set(line, LOW_SPEED_TIME, (long)PATIENCE);
    curl.set(line, ACCEPT_ENCODING, "");
    curl.set(line, USERAGENT, "OneVein");
    curl.set(line, HTTPHEADER, headers);
    curl.set(line, WRITEFUNCTION, body);
    curl.set(line, WRITEDATA, &j->out);
    curl.set(line, HEADERFUNCTION, header);
    curl.set(line, HEADERDATA, &j->headers);
    bool get = !strcmp(method, "GET"), post = !strcmp(method, "POST");
    if (!strcmp(method, "HEAD")) curl.set(line, NOBODY, 1L);
    else if (post) curl.set(line, POST, 1L);
    else if (!get) curl.set(line, CUSTOMREQUEST, method);
    if (!get && (post || j->size)) {
        curl.set(line, POSTFIELDSIZE_LARGE, (int64_t)j->size);
        curl.set(line, POSTFIELDS, (const char *)j->body);
    }

    int bad = curl.run(line);
    if (bad) {
        fprintf(stderr, "OneVein: no answer from %s: %s\n", url, curl.say(bad));
        j->why = bad == TIMED_OUT ? SLOW : offline() ? OFFLINE : UNKNOWN;
        j->headers.size = j->out.size = 0;
    } else {
        long status = 0;
        curl.about(line, RESPONSE_CODE, &status);
        j->status = (uint32_t)status;
    }
    curl.drop(headers);
    curl.close(line);
}

/// Runs a shell command and writes the first line it prints to `out`. Returns the number it ended with.
static int run(const char *command, char *out, size_t room) {
    *out = 0;
    FILE *p = popen(command, "r");
    if (!p) return 127;
    if (!fgets(out, (int)room, p)) *out = 0;
    out[strcspn(out, "\n")] = 0;
    char rest[256];
    while (fgets(rest, sizeof rest, p)) { }
    int end = pclose(p);
    return WIFEXITED(end) ? WEXITSTATUS(end) : 127;
}

void dark(Job *j) {
    char say[256];
    // Every newer desktop answers this one: 1 is dark, 2 is light, and 0 is no wish.
    run("gdbus call --session --timeout 1 --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop"
        " --method org.freedesktop.portal.Settings.Read org.freedesktop.appearance color-scheme 2>/dev/null", say, sizeof say);
    if (!strstr(say, "uint32")) run("gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null", say, sizeof say);
    j->status = strstr(say, "uint32 1") || strstr(say, "dark");
}

void open_link(Job *j) {
    pid_t child = fork();
    if (child == 0) {
        // The shell ends at once, so the browser belongs to nobody and outlives the app.
        execl("/bin/sh", "sh", "-c", "xdg-open \"$1\" >/dev/null 2>&1 &", "sh", j->words, (char *)NULL);
        _exit(127);
    }
    if (child > 0) waitpid(child, NULL, 0);
}

void pick(Job *j) {
    char path[4096];
    int end = run("zenity --file-selection --title='Pick a photo' --file-filter='Pictures | *.jpg *.jpeg *.png *.gif *.webp *.bmp"
        " *.JPG *.JPEG *.PNG' 2>/dev/null", path, sizeof path);
    if (end == 127) end = run("kdialog --title 'Pick a photo' --getopenfilename \"$HOME\" 'image/jpeg image/png image/gif image/webp image/bmp'"
        " 2>/dev/null", path, sizeof path);
    if (end == 127) { fputs("OneVein: picking a file needs zenity or kdialog, and neither is on this computer\n", stderr); return; }
    j->status = 1;
    if (end == 0) pile(&j->out, path, strlen(path));
}

typedef struct { void (*work)(Job *); Job *job; } Start;

static void *run_job(void *with) {
    Start s = *(Start *)with;
    free(with);
    s.work(s.job);
    return NULL;
}

bool start(void (*work)(Job *), Job *j) {
    Start *with = malloc(sizeof *with);
    if (!with) return false;
    *with = (Start){ work, j };
    pthread_t thread;
    if (pthread_create(&thread, NULL, run_job, with)) { free(with); return false; }
    pthread_detach(thread);
    return true;
}
