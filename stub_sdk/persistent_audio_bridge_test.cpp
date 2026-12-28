#include "audio_bridge.h"
#include "..\relay\server.h"
#include "..\ticket_service\text_util.h"
#include <atomic>
#include <cstdio>

#pragma comment(lib, "ws2_32.lib")

namespace {
std::atomic<bool> in_match{false};
std::string room() { return in_match.load() ? "match" : ""; }
}

int main() {
	using namespace voice_relay;
	// Same mode the standalone voice client's Start-UT4Voice.ps1 sets to
	// enable version.dll's hooks. It deliberately never writes
	// NCP_CONVERGENCE_SESSION_FILE (that is only the isolated launcher's
	// job), so this exercises the persistent, account-bound TicketStore path
	// rather than the isolated per-launch session file path.
	SetEnvironmentVariableA("NCP_CONVERGENCE_MODE", "session");
	SetEnvironmentVariableW(L"NCP_CONVERGENCE_SESSION_FILE", nullptr);
	secure::Key transport{}, signing{};
	transport.fill(17);
	signing.fill(39);
	SetEnvironmentVariableA("VIVOX_RELAY_KEY", ticket_service::hex_encode(transport.data(), transport.size()).c_str());
	SetEnvironmentVariableA("VIVOX_TICKET_KEY", ticket_service::hex_encode(signing.data(), signing.size()).c_str());
	Ticket ticket;
	ticket.account_id.fill(5);
	ticket.expires_at_unix = unix_time_now() + 9;
	std::vector<std::uint8_t> bytes;
	std::string error;
	secure::Key account_transport{};
	Server server;
	if (!issue_ticket(signing, ticket, bytes, error) ||
		!secure::derive_account_transport_key(signing, ticket.account_id, account_transport, error) ||
		!TicketStore::save(bytes, error) ||
		!TicketStore::save(std::vector<std::uint8_t>(account_transport.begin(), account_transport.end()), error,
			secure::enrolled_key_path()) || !server.start(0, error)) {
		std::fprintf(stderr, "test setup failed: %s\n", error.c_str());
		return 1;
	}
	stub_sdk::AudioBridge::room_hook = room;
	stub_sdk::AudioBridge bridge;
	PersistentSession peer;
	bool peerStarted = false;
	bool departure = false;
	std::vector<SessionEvent> events;
	bridge.start_tracking("127.0.0.1", server.port());
	int failures = 0;
	auto check = [&](bool ok, const char* text) {
		std::printf("%s: %s\n", ok ? "PASS" : "FAIL", text);
		if (!ok) ++failures;
	};
	check(!bridge.muted(), "outside a match the standalone microphone is forced open");
	bridge.set_voice_chat_enabled(false);
	check(!bridge.voice_chat_enabled() && !bridge.muted(), "outside-game force-open overrides the Voice Chat checkbox");
	bridge.set_voice_chat_enabled(true);
	check(bridge.voice_chat_enabled() && !bridge.muted(), "re-enabling Voice Chat preserves outside-game force-open");
	auto pump = [&](int milliseconds) {
		const auto end = GetTickCount64() + milliseconds;
		while (GetTickCount64() < end) {
			if (!server.tick(5, error)) return false;
			if (peerStarted) {
				if (!peer.tick(GetTickCount64(), 0, events, error)) return false;
				for (const auto& event : events)
					if (event.kind == SessionEvent::Kind::sender_departed) departure = true;
			}
		}
		return true;
	};
	bool ok = pump(1500);
	check(ok && bridge.relay_connected() && server.connection_count() == 1 && !bridge.active(),
		"menu establishes one authenticated relay connection without opening audio");
	check(bridge.force_open_mic() && !bridge.muted(),
		"outside a match the microphone is forced open");
	bridge.set_muted(true);
	check(!bridge.muted(), "outside-game force-open overrides the checkbox mute state");
	peerStarted = peer.start("127.0.0.1", server.port(), bytes, GetTickCount64(), error) && peer.set_room("match", error);
	ok = ok && peerStarted && pump(1500) && peer.in_desired_room();
	in_match.store(true);
	ok = ok && pump(1500);
	check(ok && bridge.relay_connected() && server.connection_count() == 2,
		"entering a match does not create another relay connection and keeps tracking audio enabled");
	check(!bridge.force_open_mic() && bridge.muted(),
		"entering a match disables force-open and honors the Voice Chat checkbox");
	bridge.set_muted(false);
	bridge.set_voice_chat_enabled(false);
	check(bridge.muted(), "in-game Voice Chat checkbox mutes capture and playback");
	bridge.set_voice_chat_enabled(true);
	check(!bridge.muted(), "in-game Voice Chat re-enable restores capture and playback");
	check(!bridge.muted(), "in-game unmute re-enables capture");
	in_match.store(false);
	bridge.set_audio_enabled(false);
	ok = ok && pump(1000);
	check(bridge.force_open_mic() && !bridge.muted(),
		"leaving a match restores force-open microphone behavior");
	check(ok && departure && bridge.relay_connected() && server.connection_count() == 2 && !bridge.active(),
		"leaving the match notifies peers, closes audio and keeps the relay connection");
	peer.stop();
	peerStarted = false;
	while (ok && unix_time_now() <= ticket.expires_at_unix) ok = pump(100);
	const auto port = server.port();
	server.close();
	ticket.expires_at_unix = unix_time_now() + 60;
	ok = ok && issue_ticket(signing, ticket, bytes, error) && TicketStore::save(bytes, error) && server.start(port, error);
	ok = ok && pump(7500);
	check(ok && bridge.relay_connected() && server.connection_count() == 1,
		"reconnect reloads a renewed ticket after the original expires");
	bridge.stop();
	ok = ok && pump(200);
	check(ok && server.connection_count() == 0, "stopping the bridge releases the relay connection");
	server.close();
	SetEnvironmentVariableA("NCP_CONVERGENCE_MODE", nullptr);
	if (!TicketStore::clear() || !TicketStore::clear(secure::enrolled_key_path())) {
		std::fprintf(stderr, "could not remove test credentials\n"); ++failures;
	}
	SetEnvironmentVariableA("NCP_CONVERGENCE_MODE", nullptr);
	return failures ? 1 : 0;
}
