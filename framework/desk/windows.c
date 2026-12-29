// Windows. Everything in here comes with the system.
#include "system.h"
#include <winsock2.h>
#include <windows.h>
#include <commdlg.h>
#include <objbase.h>
#include <process.h>
#include <shellapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <winhttp.h>

/// `text` in the letters that Windows uses. The caller frees it.
static wchar_t *wide(const char *text) {
    int size = MultiByteToWideChar(CP_UTF8, 0, text, -1, NULL, 0);
    wchar_t *out = calloc((size_t)size + 1, sizeof *out);
    if (out) MultiByteToWideChar(CP_UTF8, 0, text, -1, out, size);
    return out;
}

/// Puts `text` in `p` as UTF-8.
static void narrow(Pile *p, const wchar_t *text) {
    int size = WideCharToMultiByte(CP_UTF8, 0, text, -1, NULL, 0, NULL, NULL);
    char *out = calloc((size_t)size + 1, 1);
    if (!out) return;
    WideCharToMultiByte(CP_UTF8, 0, text, -1, out, size, NULL, NULL);
    pile(p, out, strlen(out));
    free(out);
}

/// Whether there is no way out to the internet. Nothing is sent for this.
static bool offline(void) {
    WSADATA about;
    if (WSAStartup(MAKEWORD(2, 2), &about)) return false;
    SOCKET s = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in to = { .sin_family = AF_INET, .sin_port = htons(53), .sin_addr.s_addr = htonl(0x08080808) };
    bool no = s != INVALID_SOCKET && connect(s, (struct sockaddr *)&to, sizeof to) && WSAGetLastError() == WSAENETUNREACH;
    if (s != INVALID_SOCKET) closesocket(s);
    WSACleanup();
    return no;
}

static HINTERNET session;

static BOOL CALLBACK open_session(INIT_ONCE *once, void *with, void **out) {
    (void)once, (void)with, (void)out;
    session = WinHttpOpen(L"OneVein", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!session) return TRUE;
    WinHttpSetTimeouts(session, PATIENCE * 1000, PATIENCE * 1000, PATIENCE * 1000, PATIENCE * 1000);
    // Windows also offers to unpack "deflate", but not the way that most servers pack it, and then the request fails.
    DWORD unpack = WINHTTP_DECOMPRESSION_FLAG_GZIP, newer = WINHTTP_PROTOCOL_FLAG_HTTP2;
    WinHttpSetOption(session, WINHTTP_OPTION_DECOMPRESSION, &unpack, sizeof unpack);
    WinHttpSetOption(session, WINHTTP_OPTION_ENABLE_HTTP_PROTOCOL, &newer, sizeof newer);
    return TRUE;
}

/// Sends the request of `j` on `line`, and reads the answer.
static bool talk(HINTERNET line, Job *j, const char *url) {
    // An app that wants cookies keeps them itself, and nobody gets the user's Windows password.
    DWORD off = WINHTTP_DISABLE_COOKIES, never = WINHTTP_AUTOLOGON_SECURITY_LEVEL_HIGH;
    WinHttpSetOption(line, WINHTTP_OPTION_DISABLE_FEATURE, &off, sizeof off);
    WinHttpSetOption(line, WINHTTP_OPTION_AUTOLOGON_POLICY, &never, sizeof never);
    for (const char *h = next_word(j, url); h; h = next_word(j, h)) {
        wchar_t *header = wide(h);
        if (header) WinHttpAddRequestHeaders(line, header, (DWORD)-1, WINHTTP_ADDREQ_FLAG_ADD | WINHTTP_ADDREQ_FLAG_REPLACE);
        free(header);
    }
    if (!WinHttpSendRequest(line, NULL, 0, j->size ? j->body : NULL, (DWORD)j->size, (DWORD)j->size, 0)) return false;
    if (!WinHttpReceiveResponse(line, NULL)) return false;

    DWORD status = 0, size = sizeof status;
    WinHttpQueryHeaders(line, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, NULL, &status, &size, NULL);
    size = 0;
    WinHttpQueryHeaders(line, WINHTTP_QUERY_RAW_HEADERS_CRLF, NULL, NULL, &size, NULL);
    wchar_t *headers = calloc(1, size + sizeof *headers);
    if (headers && WinHttpQueryHeaders(line, WINHTTP_QUERY_RAW_HEADERS_CRLF, NULL, headers, &size, NULL)) narrow(&j->headers, headers);
    free(headers);

    uint8_t piece[16384];
    for (DWORD got = 1; got;) {
        if (!WinHttpReadData(line, piece, sizeof piece, &got) || !pile(&j->out, piece, got)) return false;
    }
    j->status = status;
    return true;
}

void fetch(Job *j) {
    static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
    InitOnceExecuteOnce(&once, open_session, NULL, NULL);
    const char *method = j->words, *url = next_word(j, method);
    if (!session || !url || j->size > 0xffffffff) return;
    wchar_t *verb = wide(method), *address = wide(url), *host = NULL;
    HINTERNET server = NULL, line = NULL;
    // A length here asks where a part is.
    URL_COMPONENTS parts = { .dwStructSize = sizeof parts, .dwHostNameLength = 1, .dwUrlPathLength = 1, .dwExtraInfoLength = 1 };
    if (verb && address && WinHttpCrackUrl(address, 0, 0, &parts)) host = calloc(parts.dwHostNameLength + 1, sizeof *host);
    if (host) {
        wmemcpy(host, parts.lpszHostName, parts.dwHostNameLength);
        // What comes after a # is not for the server.
        wchar_t *mark = wcschr(parts.lpszUrlPath, L'#');
        if (mark) *mark = 0;
        server = WinHttpConnect(session, host, parts.nPort, 0);
    }
    if (server) {
        line = WinHttpOpenRequest(server, verb, parts.lpszUrlPath, NULL, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
            parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0);
    }
    if (!line || !talk(line, j, url)) {
        DWORD bad = GetLastError();
        fprintf(stderr, "OneVein: no answer from %s: error %lu\n", url, bad);
        j->why = bad == ERROR_WINHTTP_TIMEOUT ? SLOW : offline() ? OFFLINE : UNKNOWN;
        j->headers.size = j->out.size = 0;
    }
    if (line) WinHttpCloseHandle(line);
    if (server) WinHttpCloseHandle(server);
    free(host);
    free(address);
    free(verb);
}

void dark(Job *j) {
    DWORD light = 1, size = sizeof light;
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", L"AppsUseLightTheme",
        RRF_RT_REG_DWORD, NULL, &light, &size);
    j->status = !light;
}

void open_link(Job *j) {
    wchar_t *link = wide(j->words);
    bool ready = SUCCEEDED(CoInitializeEx(NULL, COINIT_APARTMENTTHREADED));
    if (link) ShellExecuteW(NULL, L"open", link, NULL, NULL, SW_SHOWNORMAL);
    if (ready) CoUninitialize();
    free(link);
}

void pick(Job *j) {
    j->status = 1;
    wchar_t path[4096] = L"";
    OPENFILENAMEW ask = {
        .lStructSize = sizeof ask, .lpstrFile = path, .nMaxFile = sizeof path / sizeof *path, .lpstrTitle = L"Pick a photo",
        .lpstrFilter = L"Pictures\0*.jpg;*.jpeg;*.png;*.gif;*.webp;*.bmp\0", .Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_NOCHANGEDIR,
    };
    bool ready = SUCCEEDED(CoInitializeEx(NULL, COINIT_APARTMENTTHREADED));
    if (GetOpenFileNameW(&ask)) narrow(&j->out, path);
    if (ready) CoUninitialize();
}

typedef struct { void (*work)(Job *); Job *job; } Start;

static unsigned __stdcall run_job(void *with) {
    Start s = *(Start *)with;
    free(with);
    s.work(s.job);
    return 0;
}

bool start(void (*work)(Job *), Job *j) {
    Start *with = malloc(sizeof *with);
    if (!with) return false;
    *with = (Start){ work, j };
    uintptr_t thread = _beginthreadex(NULL, 0, run_job, with, 0, NULL);
    if (!thread) { free(with); return false; }
    CloseHandle((HANDLE)thread);
    return true;
}
