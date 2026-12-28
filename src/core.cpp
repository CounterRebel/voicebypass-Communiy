#include "voicebypass.h"
#include <cstdarg>
#include <cstdio>
#include <cwchar>
#include <share.h>
#include <MinHook.h>

static constexpr __int64 kMaxLogBytes = 1024 * 1024;

bool VbVoiceEnabled(void) {
    wchar_t value[16]{};
    const DWORD length = GetEnvironmentVariableW(L"NCP_CONVERGENCE_MODE", value, _countof(value));
    return length > 0 && length < _countof(value) && (
        _wcsicmp(value, L"legacy") == 0 || _wcsicmp(value, L"session") == 0);
}

static FILE* g_log = nullptr;
static wchar_t g_log_path[MAX_PATH]{};
static CRITICAL_SECTION g_cs;

void VbLog(const char* fmt, ...) {
    if (!g_log) return;
    char message[1024];
    va_list ap;
    va_start(ap, fmt);
    int messageLength = vsnprintf(message, sizeof(message), fmt, ap);
    va_end(ap);
    if (messageLength < 0) return;
    if (messageLength >= static_cast<int>(sizeof(message))) messageLength = static_cast<int>(sizeof(message)) - 1;

    EnterCriticalSection(&g_cs);
    if (!g_log) {
        LeaveCriticalSection(&g_cs);
        return;
    }
    _fseeki64(g_log, 0, SEEK_END);
    const __int64 currentSize = _ftelli64(g_log);
    if (currentSize >= 0 && currentSize + messageLength + 1 > kMaxLogBytes) {
        fclose(g_log);
        g_log = _wfsopen(g_log_path, L"w", _SH_DENYNO);
        if (!g_log) {
            LeaveCriticalSection(&g_cs);
            return;
        }
    }
    fwrite(message, 1, static_cast<size_t>(messageLength), g_log);
    fputc('\n', g_log);
    fflush(g_log);
    LeaveCriticalSection(&g_cs);
}

static void OpenLog(void) {
    wchar_t traceValue[8]{};
    const DWORD traceLength = GetEnvironmentVariableW(L"VOICEBYPASS_TRACE", traceValue, _countof(traceValue));
    if (traceLength == 0 || traceLength >= _countof(traceValue) || traceValue[0] != L'1') return;

    wchar_t* docs = nullptr; size_t n = 0;
    _wdupenv_s(&docs, &n, L"USERPROFILE");
    if (!docs) return;
    wchar_t dir[MAX_PATH];
    swprintf_s(dir, L"%s\\Documents\\UnrealTournament\\Saved\\Logs", docs);
    CreateDirectoryW(dir, nullptr);
    swprintf_s(g_log_path, L"%s\\VoiceBypass.log", dir);
    g_log = _wfsopen(g_log_path, L"a", _SH_DENYNO);
    free(docs);
}

DWORD WINAPI PollThread(LPVOID) {
    InitializeCriticalSection(&g_cs);
    if (!VbVoiceEnabled()) return 0;
    OpenLog();
    VB_LOG("[init] built %s %s", __DATE__, __TIME__);
    // UT4UU also installs MinHook detours during startup. Let it finish first;
    // racing both hook installers makes UT4UU miss IndexExpansionContent and
    // forces the game's slow full custom-content scan on every launch.
    for (int i = 0; i < 200; ++i) {
        if (GetModuleHandleW(L"UE4-UT4UU-Win64-Shipping.dll")) {
            Sleep(1000);
            break;
        }
        Sleep(50);
    }
    MH_Initialize();
    VbInstallMicOverlay();
    return 0;
}

BOOL WINAPI DllMain(HINSTANCE h, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) { DisableThreadLibraryCalls(h); CreateThread(nullptr, 0, PollThread, nullptr, 0, nullptr); }
    return TRUE;
}
