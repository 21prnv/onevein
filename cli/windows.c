// The two things a build on Windows needs from Windows itself.
#include <windows.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/// Puts an icon in the program at `path`, which ends in a zero. `pictures` has the icon in several sizes. Each is its
/// side in pixels, the length of its PNG, both in 4 bytes, and then the PNG. Returns whether it worked.
uint32_t onevein_put_icon(const uint8_t *path, size_t length, const uint8_t *pictures, size_t size) {
    wchar_t file[4096];
    if (!length || path[length - 1] || !MultiByteToWideChar(CP_UTF8, 0, (const char *)path, -1, file, 4096)) return 0;
    #pragma pack(push, 1)
    struct { uint16_t zero, icon, count; struct { uint8_t w, h, colours, none; uint16_t planes, bits; uint32_t size; uint16_t number; } all[16]; } list = { 0, 1, 0, { 0 } };
    #pragma pack(pop)
    // A virus scanner may still be reading the new program.
    for (int i = 0; i < 20; i++, Sleep(100)) {
        HANDLE update = BeginUpdateResourceW(file, FALSE);
        if (!update) continue;
        list.count = 0;
        BOOL good = TRUE;
        for (size_t at = 0; good && at + 8 <= size && list.count < 16;) {
            uint32_t side, bytes;
            memcpy(&side, pictures + at, 4);
            memcpy(&bytes, pictures + at + 4, 4);
            at += 8;
            if (bytes > size - at) return EndUpdateResourceW(update, TRUE), 0;
            uint16_t number = ++list.count;
            // A side of 256 is written as 0.
            list.all[number - 1] = (typeof(list.all[0])){ (uint8_t)side, (uint8_t)side, 0, 0, 1, 32, bytes, number };
            good = UpdateResourceW(update, RT_ICON, MAKEINTRESOURCEW(number), 0, (void *)(pictures + at), bytes);
            at += bytes;
        }
        // Blood shows icon 1 on the window.
        good = good && UpdateResourceW(update, RT_GROUP_ICON, MAKEINTRESOURCEW(1), 0, &list, 6 + list.count * sizeof list.all[0]);
        if (EndUpdateResourceW(update, !good) && good) return 1;
    }
    return 0;
}

/// Lets everything this program starts from now on end together with it, so Ctrl+C also closes the app.
void onevein_together(void) {
    HANDLE job = CreateJobObjectW(NULL, NULL);
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = { .BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE };
    SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof limits);
    AssignProcessToJobObject(job, GetCurrentProcess());
}
