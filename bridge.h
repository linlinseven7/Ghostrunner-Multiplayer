// Ghostrunner Multiplayer
#pragma once
#include <windows.h>
#include <cstdint>
#include <cstring>
#include <string>
#include <string_view>
#include "gameplay.h"

// Only the calling Lua thread uses the pipes. The Steam thread exchanges snapshots
// through these two slots, so neither participant waits on the other side for I/O.
namespace bridge {
namespace detail {
struct Slot {
    SRWLOCK lock = SRWLOCK_INIT;
    std::string latest;
    std::uint64_t replaced{};

    void put(std::string_view line) {
        AcquireSRWLockExclusive(&lock);
        if (!latest.empty()) ++replaced;
        latest.assign(line);
        ReleaseSRWLockExclusive(&lock);
    }
    std::uint64_t pendingReplacements() {
        AcquireSRWLockShared(&lock);
        const auto count = replaced;
        ReleaseSRWLockShared(&lock);
        return count;
    }
    bool take(std::string& destination, std::uint64_t* coalesced = nullptr) {
        AcquireSRWLockExclusive(&lock);
        const bool ready = !latest.empty();
        if (ready) {
            latest.swap(destination);
            latest.clear();
            if (coalesced) *coalesced += replaced;
            replaced = 0;
        }
        ReleaseSRWLockExclusive(&lock);
        return ready;
    }
};

inline Slot local, remote;
inline Slot outgoing[5], incoming[5];
inline HANDLE tx = INVALID_HANDLE_VALUE, rx = INVALID_HANDLE_VALUE;
inline HANDLE makePipe(const std::wstring& name) {
    return CreateNamedPipeW(name.c_str(), PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE,
        PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_NOWAIT | PIPE_REJECT_REMOTE_CLIENTS,
        1, 65536, 65536, 0, nullptr);
}
inline bool valid(std::string_view line) {
    return !line.empty() && line.size() <= play::maxLine && line.back() == '\n';
}
inline std::string_view readPacket() {
    DWORD available = 0, read = 0;
    if (!PeekNamedPipe(tx, nullptr, 0, nullptr, &available, nullptr) || !available || available > play::maxLine) return {};
    static char buffer[play::maxLine];
    if (!ReadFile(tx, buffer, available, &read, nullptr) || read != available) return {};
    const std::string_view line(buffer, read);
    return valid(line) ? line : std::string_view{};
}
inline bool writePacket(std::string_view line) {
    if (!valid(line)) return false;
    const DWORD size = static_cast<DWORD>(line.size());
    static char packet[sizeof(DWORD) + play::maxLine];
    std::memcpy(packet, &size, sizeof(size));
    std::memcpy(packet + sizeof(size), line.data(), size);
    DWORD written = 0;
    const DWORD length = sizeof(size) + size;
    return WriteFile(rx, packet, length, &written, nullptr) && written == length;
}
} // namespace detail

inline bool open(const wchar_t* token) {
    if (!token || detail::tx != INVALID_HANDLE_VALUE) return false;
    const std::wstring id(token, 32);
    if (id.find_first_not_of(L"0123456789abcdefABCDEF") != std::wstring::npos) return false;
    const auto name = L"\\\\.\\pipe\\GRC6-" + id;
    const HANDLE tx = detail::makePipe(name + L"-tx");
    if (tx == INVALID_HANDLE_VALUE) return false;
    const HANDLE rx = detail::makePipe(name + L"-rx");
    if (rx == INVALID_HANDLE_VALUE) {
        CloseHandle(tx);
        return false;
    }
    detail::tx = tx;
    detail::rx = rx;
    return true;
}

inline void clearSeat(int seat, std::uint64_t* coalesced = nullptr) {
    std::string stale;
    detail::outgoing[seat].take(stale, coalesced);
    detail::incoming[seat].take(stale);
}

inline void clear() {
    for (int seat = 1; seat <= 4; ++seat) clearSeat(seat);
    std::string stale;
    detail::local.take(stale);
    detail::remote.take(stale);
}

inline bool pullLocal(std::string& latest) {
    return detail::local.take(latest);
}
inline void pushRemote(std::string_view line) {
    if (detail::valid(line)) detail::remote.put(line);
}
} // namespace bridge

// Lua passes one true argument. Returning one result reuses that stack value,
// without linking another Lua runtime into the game or accessing VM internals.
extern "C" __declspec(dllexport) int SteamOffer(void*) {
    using namespace bridge::detail;
    const auto line = readPacket();
    if (line.empty()) return 0;
    if (line[0] >= '1' && line[0] <= '4') outgoing[line[0] - '0'].put(line.substr(1));
    else local.put(line);
    return 1;
}

extern "C" __declspec(dllexport) int SteamTake(void*) {
    using namespace bridge::detail;
    static std::string data;
    for (int seat = 1; seat <= 4; ++seat) {
        if (incoming[seat].take(data)) {
            data.insert(data.begin(), char('0' + seat));
            return writePacket(data);
        }
    }
    return remote.take(data) && writePacket(data);
}

extern "C" __declspec(dllexport) int SteamClipCopy(void*) {
    using namespace bridge::detail;
    const auto packet = readPacket();
    if (packet.size() <= 1) return 0;
    const std::string_view utf8(packet.data(), packet.size() - 1);
    const int wideLen = MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
    if (wideLen <= 0 || wideLen > 256) return 0;
    if (!OpenClipboard(nullptr)) return 0;
    bool ok = false;
    if (EmptyClipboard()) {
        if (HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, static_cast<SIZE_T>(wideLen + 1) * sizeof(wchar_t))) {
            if (auto* dst = static_cast<wchar_t*>(GlobalLock(mem))) {
                MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), dst, wideLen);
                dst[wideLen] = L'\0';
                GlobalUnlock(mem);
                if (SetClipboardData(CF_UNICODETEXT, mem)) ok = true;
                else GlobalFree(mem);
            } else {
                GlobalFree(mem);
            }
        }
    }
    CloseClipboard();
    return ok ? 1 : 0;
}

extern "C" __declspec(dllexport) int SteamClipPaste(void*) {
    using namespace bridge::detail;
    if (!IsClipboardFormatAvailable(CF_UNICODETEXT) || !OpenClipboard(nullptr)) return 0;
    std::string utf8;
    if (HANDLE data = GetClipboardData(CF_UNICODETEXT)) {
        if (const auto* wide = static_cast<const wchar_t*>(GlobalLock(data))) {
            const size_t maxChars = wcsnlen(wide, 256);
            if (maxChars > 0) {
                const int bytes = WideCharToMultiByte(CP_UTF8, 0, wide, static_cast<int>(maxChars), nullptr, 0, nullptr, nullptr);
                if (bytes > 0 && bytes <= 1024) {
                    utf8.resize(static_cast<size_t>(bytes));
                    WideCharToMultiByte(CP_UTF8, 0, wide, static_cast<int>(maxChars), utf8.data(), bytes, nullptr, nullptr);
                }
            }
            GlobalUnlock(data);
        }
    }
    CloseClipboard();
    if (utf8.empty()) return 0;
    const DWORD size = static_cast<DWORD>(utf8.size());
    char packet[sizeof(DWORD) + 1024];
    std::memcpy(packet, &size, sizeof(size));
    std::memcpy(packet + sizeof(size), utf8.data(), size);
    DWORD written = 0;
    const DWORD length = sizeof(size) + size;
    return (WriteFile(rx, packet, length, &written, nullptr) && written == length) ? 1 : 0;
}
