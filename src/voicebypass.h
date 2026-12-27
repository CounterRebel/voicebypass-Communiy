#pragma once
#include <windows.h>

// Returns true only for the Community Launcher's managed voice session mode.
bool VbVoiceEnabled(void);
void VbLog(const char* fmt, ...);
void VbInstallMicOverlay(void);
#define VB_LOG(fmt, ...) VbLog(fmt, ##__VA_ARGS__)
