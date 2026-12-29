#pragma once
#include <windows.h>
#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstdlib>
#include <cwchar>
#include <string>

namespace stub_sdk {
inline constexpr char default_relay_host[] = "voice.ut4convergence.com";

inline bool valid_relay_host(const std::string& host, std::string& error) {
	if (host.empty() || host.size() >= 255 || !std::all_of(host.begin(), host.end(), [](unsigned char c) {
		return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
			(c >= '0' && c <= '9') || c == '.' || c == '-';
	})) {
		error = "invalid relay host";
		return false;
	}
	return true;
}

inline bool normalize_relay_host(std::string& host, std::string& error) {
	if (!valid_relay_host(host, error)) return false;
	std::string normalized = host;
	std::transform(normalized.begin(), normalized.end(), normalized.begin(), [](unsigned char c) {
		return static_cast<char>(std::tolower(c));
	});
	const std::string sslip_suffix = ".sslip.io";
	const bool stale_sslip = normalized.size() > sslip_suffix.size() &&
		normalized.compare(normalized.size() - sslip_suffix.size(), sslip_suffix.size(), sslip_suffix) == 0;
	const bool numeric_ip = !normalized.empty() && std::all_of(normalized.begin(), normalized.end(), [](unsigned char c) {
		return (c >= '0' && c <= '9') || c == '.';
	});
	if (stale_sslip || numeric_ip) host = default_relay_host;
	else host = normalized;
	return true;
}

struct ConnectionConfig {
	std::string host = default_relay_host;
	std::uint16_t port = 52020;
};

inline bool connection_config_path(std::wstring& path, std::string& error) {
	DWORD size = GetEnvironmentVariableW(L"LOCALAPPDATA", nullptr, 0);
	if (size == 0) {
		error = "LOCALAPPDATA is unavailable for voice configuration";
		return false;
	}
	path.assign(size, L'\0');
	DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", &path[0], size);
	if (length == 0 || length >= size) {
		error = "could not resolve voice configuration directory";
		return false;
	}
	path.resize(length);
	path += L"\\UT4VoiceRelay\\connection.ini";
	return true;
}

inline bool read_connection_config(const std::wstring& path, ConnectionConfig& config, std::string& error) {
	DWORD attributes = GetFileAttributesW(path.c_str());
	if (attributes == INVALID_FILE_ATTRIBUTES) {
		DWORD code = GetLastError();
		if (code == ERROR_FILE_NOT_FOUND || code == ERROR_PATH_NOT_FOUND) return true;
		error = "cannot inspect voice connection configuration";
		return false;
	}
	if (attributes & FILE_ATTRIBUTE_DIRECTORY) {
		error = "voice connection configuration is a directory";
		return false;
	}
	wchar_t host[256]{}, port[16]{};
	DWORD host_length = GetPrivateProfileStringW(L"Connection", L"relay_host", L"", host, 256, path.c_str());
	DWORD port_length = GetPrivateProfileStringW(L"Connection", L"relay_port", L"", port, 16, path.c_str());
	if (host_length == 0 || host_length >= 255 || port_length == 0 || port_length >= 15) {
		error = "voice connection configuration requires relay_host and relay_port";
		return false;
	}
	for (DWORD i = 0; i < host_length; ++i) {
		const wchar_t c = host[i];
		if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
			(c >= '0' && c <= '9') || c == '.' || c == '-')) {
			error = "invalid relay host in voice connection configuration";
			return false;
		}
	}
	for (DWORD i = 0; i < port_length; ++i) {
		if (port[i] < '0' || port[i] > '9') {
			error = "invalid relay port in voice connection configuration";
			return false;
		}
	}
	unsigned long parsed = std::wcstoul(port, nullptr, 10);
	if (parsed == 0 || parsed > 65535) {
		error = "invalid relay port in voice connection configuration";
		return false;
	}
	config.host.clear();
	for (DWORD i = 0; i < host_length; ++i) config.host.push_back(static_cast<char>(host[i]));
	config.port = static_cast<std::uint16_t>(parsed);
	return true;
}

inline bool resolve_connection_config(const std::wstring& path, ConnectionConfig& config,
	const std::string& launcher_host, const std::string& launcher_port, std::string& error) {
	if (!read_connection_config(path, config, error) || !normalize_relay_host(config.host, error)) return false;
	if (!launcher_host.empty()) {
		if (!valid_relay_host(launcher_host, error)) return false;
		config.host = launcher_host;
	}
	if (!launcher_port.empty()) {
		if (!std::all_of(launcher_port.begin(), launcher_port.end(), [](unsigned char c) {
			return c >= '0' && c <= '9';
		})) {
			error = "invalid launcher relay port";
			return false;
		}
		char* end = nullptr;
		const unsigned long parsed = std::strtoul(launcher_port.c_str(), &end, 10);
		if (end != launcher_port.c_str() + launcher_port.size() || parsed == 0 || parsed > 65535) {
			error = "invalid launcher relay port";
			return false;
		}
		config.port = static_cast<std::uint16_t>(parsed);
	}
	return true;
}
}
