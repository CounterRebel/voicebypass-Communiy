#include "connection_config.h"
#include <cstdio>

int main() {
	wchar_t temp[MAX_PATH]{}, path[MAX_PATH]{};
	if (!GetTempPathW(MAX_PATH, temp) || !GetTempFileNameW(temp, L"vbc", 0, path)) return 1;
	int failures = 0;
	auto check = [&](bool condition, const char* message) {
		std::printf("%s: %s\n", condition ? "PASS" : "FAIL", message);
		if (!condition) ++failures;
	};
	stub_sdk::ConnectionConfig config;
	std::string error;
	check(DeleteFileW(path) && stub_sdk::read_connection_config(path, config, error) &&
		config.host == "voice.ut4convergence.com" && config.port == 52020,
		"missing file uses the owned relay hostname");
	std::string migrated = "158.120.70.115";
	check(stub_sdk::normalize_relay_host(migrated, error) && migrated == "voice.ut4convergence.com",
		"numeric relay host migrates to the owned hostname");
	std::string custom = "Relay.Example.org";
	check(stub_sdk::normalize_relay_host(custom, error) && custom == "relay.example.org",
		"custom configured relay host remains supported");
	std::string rejected = "invalid host";
	check(!stub_sdk::normalize_relay_host(rejected, error), "malformed relay hostname is rejected");
	check(WritePrivateProfileStringW(L"Connection", L"relay_host", L"relay.example.org", path) &&
		WritePrivateProfileStringW(L"Connection", L"relay_port", L"12345", path) &&
		stub_sdk::read_connection_config(path, config, error) &&
		config.host == "relay.example.org" && config.port == 12345, "configured endpoint is read");
	check(WritePrivateProfileStringW(L"Connection", L"relay_port", L"65536", path) &&
		!stub_sdk::read_connection_config(path, config, error), "invalid port is rejected");
	check(WritePrivateProfileStringW(L"Connection", L"relay_host", L"file.example.org", path) &&
		WritePrivateProfileStringW(L"Connection", L"relay_port", L"12345", path) &&
		stub_sdk::resolve_connection_config(path, config, "Signed.Launcher.Example", "23456", error) &&
		config.host == "Signed.Launcher.Example" && config.port == 23456,
		"launcher host and port override the persisted custom endpoint without rewriting launcher host");
	check(WritePrivateProfileStringW(L"Connection", L"relay_host", L"158.120.70.115", path) &&
		WritePrivateProfileStringW(L"Connection", L"relay_port", L"12345", path) &&
		stub_sdk::resolve_connection_config(path, config, "Signed.Custom.Host", "34567", error) &&
		config.host == "Signed.Custom.Host" && config.port == 34567,
		"launcher endpoint overrides stale numeric persisted relay settings unchanged");
	check(stub_sdk::resolve_connection_config(path, config, "", "", error) &&
		config.host == "voice.ut4convergence.com" && config.port == 12345,
		"stale numeric persisted relay host migrates when no launcher override is present");
	check(WritePrivateProfileStringW(L"Connection", L"relay_port", L"1234", path) &&
		WritePrivateProfileStringW(L"Connection", L"relay_host", L"invalid host", path) &&
		!stub_sdk::read_connection_config(path, config, error), "invalid host is rejected");
	check(DeleteFileW(path) != FALSE, "fixture removed");
	return failures ? 1 : 0;
}
