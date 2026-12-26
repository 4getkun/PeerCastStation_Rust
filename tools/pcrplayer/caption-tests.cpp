// Run on a Windows desktop with mixed display scales. Build in an x64 developer prompt:
// cl /std:c++17 /EHsc /DUNICODE caption-tests.cpp user32.lib gdi32.lib
#include <windows.h>
#include <cstdio>
#include "CaptionFont.h"

static BOOL CALLBACK CheckMonitor(HMONITOR monitor, HDC, LPRECT area, LPARAM data) {
    const auto window = reinterpret_cast<HWND>(data);
    // Move without resizing, as when dragging a system-DPI-aware player.
    if (!SetWindowPos(window, nullptr, area->left + 32, area->top + 32, 0, 0,
            SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW)
        || MonitorFromWindow(window, MONITOR_DEFAULTTONULL) != monitor) return FALSE;

    DwmFlush();
    TITLEBARINFOEX title = {};
    title.cbSize = sizeof(title);
    SendMessageW(window, WM_GETTITLEBARINFOEX, 0, reinterpret_cast<LPARAM>(&title));
    const HWND caption = FindWindowExW(window, nullptr, L"PCRPlayerReadableCaption", nullptr);
    RECT child = {};
    const RECT& minimize = title.rgrect[2];
    if (!IsWindowVisible(caption) || !GetWindowRect(caption, &child)
        || IsRectEmpty(&child) || IsRectEmpty(&minimize)) return FALSE;

    std::printf("Monitor (%ld, %ld): caption right %ld, minimize left %ld\n",
        area->left, area->top, child.right, minimize.left);
    return child.right <= minimize.left;
}

int main() {
    if (!SetProcessDPIAware()) return 1;
    WNDCLASSW cls = {};
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpfnWndProc = DefWindowProcW;
    cls.lpszClassName = L"PCRPlayerCaptionTest";
    if (!RegisterClassW(&cls)) return 1;
    HWND window = CreateWindowW(cls.lpszClassName, L"Caption test", WS_OVERLAPPEDWINDOW,
        32, 32, 720, 400, nullptr, nullptr, cls.hInstance, nullptr);
    if (!window || !player_caption::Install(window, true)) return 1;
    const BOOL passed = EnumDisplayMonitors(nullptr, nullptr, CheckMonitor,
        reinterpret_cast<LPARAM>(window));
    DestroyWindow(window);
    return passed ? 0 : 1;
}
