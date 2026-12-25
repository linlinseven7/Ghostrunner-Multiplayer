// Ghostrunner Multiplayer
// Consume the actual Lua samples written by check-gameplay-lua.py.
#include "gameplay.h"
#include <cassert>
#include <cstdio>

#ifdef NDEBUG
#error Tests require active assertions
#endif

static void roundTrip(const char* filename, bool host, bool receiverHost) {
    auto input = std::fopen(filename, "rb");
    assert(input);
    play::Channel sender(host, receiverHost), receiver(receiverHost, host);
    int bases = 0, updates = 0;
    char buffer[play::maxLine + 1];
    while (std::fgets(buffer, sizeof(buffer), input)) {
        const std::string_view line(buffer);
        std::string decoded;
        assert(sender.publish(line, [&](std::string_view packet, bool reliable) {
            if (reliable) ++bases;
            else ++updates;
            return receiver.receive(packet, reliable, decoded);
        }));
        assert(decoded == line);
    }
    assert(std::feof(input) && bases && updates);
    std::fclose(input);
    std::printf("%s PASS: %d reliable, %d transient, byte-exact reconstruction\n", filename, bases, updates);
}

int main() {
    roundTrip("poses-host.txt", true, false);
    roundTrip("poses-guest.txt", false, true);
    roundTrip("poses-guest.txt", false, false);
}