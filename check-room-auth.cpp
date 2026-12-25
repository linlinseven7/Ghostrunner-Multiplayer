// Ghostrunner Multiplayer
#undef NDEBUG
#define NOMINMAX
#include "room-auth.h"
#include <cassert>
#include <string>

using namespace trial;
namespace {
constexpr Id lobby = 109775242900333706ULL;
constexpr Id host = 76561197960265740ULL;
constexpr Id guest = host + 1;
constexpr std::string_view password = u8"测试 password";

struct Session {
    RoomAuth owner, visitor;
    RoomKey roomKey;
    std::string challenge, proof, answer;

    static auto capture(std::string& record) {
        return [&record](const void* data, size_t size) {
            record.assign(static_cast<const char*>(data), size);
            assert(record.find(password) == std::string::npos);
            return true;
        };
    }
    Session() {
        assert(roomKey.set(password));
        assert(owner.start(true, lobby, host, guest, roomKey, capture(challenge)));
        assert(visitor.start(false, lobby, host, guest, roomKey, capture(answer)));
        assert(!challenge.empty() && answer.empty() && !owner.ready && !visitor.ready);
    }
    bool respond(std::string_view key = password) {
        RoomKey guestKey;
        assert(guestKey.set(key));
        return visitor.receive(challenge.data(), challenge.size(), guestKey, capture(proof));
    }
    bool verify() {
        return owner.receive(proof.data(), proof.size(), roomKey, capture(answer));
    }
    bool confirm(std::string_view key = password) {
        RoomKey guestKey;
        assert(guestKey.set(key));
        return visitor.receive(answer.data(), answer.size(), guestKey, capture(challenge));
    }
};

void successAndReplay() {
    Session first;
    assert(first.respond() && !first.visitor.ready && !first.owner.ready);
    // Fix1 computes its proof with one-shot BCryptHash.
    auto input = first.challenge + first.proof.substr(64);
    input[4] = 2;
    UCHAR legacy[32];
    assert(BCryptHash(BCRYPT_HMAC_SHA256_ALG_HANDLE, reinterpret_cast<PUCHAR>(const_cast<char*>(password.data())),
                      static_cast<ULONG>(password.size()), reinterpret_cast<PUCHAR>(input.data()),
                      static_cast<ULONG>(input.size()), legacy, sizeof(legacy)) >= 0);
    assert(std::memcmp(legacy, first.proof.data() + 32, sizeof(legacy)) == 0);
    assert(first.verify() && first.owner.ready && !first.visitor.ready);
    assert(first.confirm() && first.visitor.ready);
    assert(!first.verify() && !first.confirm());
    Session second;
    assert(first.challenge != second.challenge);
    second.proof = first.proof;
    assert(!second.verify() && !second.owner.ready);
    Session third;
    third.challenge = first.challenge;
    assert(third.respond() && third.proof != first.proof);
    third.answer = first.answer;
    assert(!third.confirm() && !third.visitor.ready);
}

void wrongPassword() {
    Session test;
    assert(test.respond("wrong"));
    assert(!test.verify() && test.owner.rejected && !test.owner.ready);
    assert(!test.confirm("wrong") && test.visitor.rejected && !test.visitor.ready);
    assert(!test.verify() && !test.respond());
}

void invalidPackets() {
    for (int offset : {0, 4, 8, 16, 24}) {
        Session test;
        test.challenge[offset] ^= 1;
        assert(!test.respond() && !test.visitor.ready && test.proof.empty());
    }
    Session shortRequest;
    shortRequest.challenge.pop_back();
    assert(!shortRequest.respond());
    Session longProof;
    assert(longProof.respond());
    longProof.proof += 'x';
    assert(!longProof.verify() && !longProof.owner.rejected);
    Session altered;
    assert(altered.respond());
    altered.proof.back() ^= 1;
    assert(!altered.verify() && !altered.owner.ready);
    Session reflected;
    assert(reflected.respond() && reflected.verify());
    std::memcpy(reflected.answer.data() + 32, reflected.proof.data() + 32, 32);
    assert(!reflected.confirm() && !reflected.visitor.ready);
    Session repeated;
    assert(repeated.respond() && !repeated.respond() && repeated.verify());
    assert(!repeated.confirm() && !repeated.visitor.ready);
}

void failedSend() {
    auto fail = [](const void*, size_t) { return false; };
    RoomAuth auth;
    RoomKey key;
    assert(!auth.start(true, lobby, host, guest, key, fail));
    assert(key.set(password));
    assert(!auth.start(true, lobby, host, host, key, fail));
    assert(!auth.start(true, lobby, host, guest, key, fail) && !auth.ready);
    Session test;
    assert(test.respond());
    assert(!test.owner.receive(test.proof.data(), test.proof.size(), key, fail));
    assert(!test.owner.ready && !test.verify());
}
} // namespace

int main() {
    successAndReplay();
    wrongPassword();
    invalidPackets();
    failedSend();
    std::puts("Room auth PASS: UTF-8 password, mutual proof, rejection, fresh nonces, replay, role and IDs, malformed packets, send failure");
}
