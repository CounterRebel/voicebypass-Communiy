// Minimal synchronous HTTPS request helper shared by anything in this
// project that needs to call a JSON HTTP API from native code: the
// ticket-issuing service's own calls to UT4MasterServer
// (winhttp_master_client.h) and tools/voice_login.cpp's calls to both
// UT4MasterServer and this project's own ticket-issuing service. Built on
// WinHTTP (built into Windows -- no new third-party dependency).
#pragma once

#include <windows.h>
#include <winhttp.h>
#include <string>
#include <vector>

#pragma comment(lib, "winhttp.lib")

namespace ticket_service {

inline std::wstring widen_utf8(const std::string& text) {
	if (text.empty()) return std::wstring();
	int length = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
	std::wstring wide(static_cast<std::size_t>(length), L'\0');
	MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), wide.data(), length);
	return wide;
}

inline std::string url_encode(const std::string& text) {
	static const char* hex = "0123456789ABCDEF";
	std::string out;
	out.reserve(text.size());
	for (unsigned char c : text) {
		if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
			c == '-' || c == '_' || c == '.' || c == '~') {
			out.push_back(static_cast<char>(c));
		} else {
			out.push_back('%');
			out.push_back(hex[c >> 4]);
			out.push_back(hex[c & 0x0F]);
		}
	}
	return out;
}

inline void CALLBACK winhttp_status_callback(HINTERNET, DWORD_PTR context, DWORD status,
	LPVOID status_information, DWORD status_information_length) {
	if (status != WINHTTP_CALLBACK_STATUS_SECURE_FAILURE || context == 0 ||
		status_information == nullptr || status_information_length < sizeof(DWORD)) return;
	*reinterpret_cast<DWORD*>(context) |= *static_cast<DWORD*>(status_information);
}

inline std::string secure_failure_description(DWORD flags) {
	std::vector<std::string> reasons;
	if (flags & WINHTTP_CALLBACK_STATUS_FLAG_CERT_REV_FAILED) reasons.push_back("certificate revocation check failed");
	if (flags & WINHTTP_CALLBACK_STATUS_FLAG_INVALID_CERT) reasons.push_back("invalid certificate");
	if (flags & WINHTTP_CALLBACK_STATUS_FLAG_CERT_REVOKED) reasons.push_back("certificate revoked");
	if (flags & WINHTTP_CALLBACK_STATUS_FLAG_INVALID_CA) reasons.push_back("untrusted certificate authority");
	if (flags & WINHTTP_CALLBACK_STATUS_FLAG_CERT_CN_INVALID) reasons.push_back("certificate name mismatch");
	if (flags & WINHTTP_CALLBACK_STATUS_FLAG_CERT_DATE_INVALID) reasons.push_back("certificate date invalid");
	if (flags & WINHTTP_CALLBACK_STATUS_FLAG_SECURITY_CHANNEL_ERROR) reasons.push_back("Schannel security error");
	if (reasons.empty()) return "TLS secure-channel failure (Windows reported no certificate details)";
	std::string text = "TLS secure-channel failure: ";
	for (std::size_t i = 0; i < reasons.size(); ++i) {
		if (i != 0) text += ", ";
		text += reasons[i];
	}
	return text;
}

// Issues one blocking, always-TLS HTTPS request and reads a bounded response
// body. extra_headers/content_type/body/response are all UTF-8. Returns
// false (with error set) on any transport failure or a non-200 response, so
// callers never have to separately check status_code themselves.
// transport_failure is set to true only when the failure happened below the
// HTTP layer (DNS/connect/TLS/timeout), as opposed to a well-formed non-200
// response, so https_request() knows which failures are worth retrying.
inline bool https_request_once(const std::wstring& host, INTERNET_PORT port, const std::wstring& method,
	const std::wstring& path, const std::string& extra_headers, const std::string& content_type,
	const std::string& body, std::string& response, std::string& error, bool& transport_failure,
	bool& secure_channel_failure, bool force_tls12 = true, bool ignore_revocation_offline = false) {
	transport_failure = false;
	secure_channel_failure = false;
	HINTERNET session = WinHttpOpen(L"UT4VoiceRelay/1", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
		WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
	if (!session) { error = "WinHttpOpen failed: " + std::to_string(GetLastError()); transport_failure = true; return false; }
	// Normally we pin to TLS 1.2 so modern negotiation always wins, but on a
	// Schannel stack where explicitly overriding the protocol list itself is
	// what's rejected (e.g. restrictive local TLS policy), https_request()
	// retries with force_tls12=false so WinHTTP falls back to whatever the
	// OS already negotiates by default instead of hard failing every time.
	if (force_tls12) {
		DWORD secure_protocols = WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2;
		if (!WinHttpSetOption(session, WINHTTP_OPTION_SECURE_PROTOCOLS, &secure_protocols, sizeof(secure_protocols))) {
			error = "Could not enable TLS 1.2: " + std::to_string(GetLastError());
			transport_failure = true;
			WinHttpCloseHandle(session);
			return false;
		}
	}
	// DNS should fail quickly, but a slow TCP or TLS handshake gets enough time
	// to complete without hanging account setup indefinitely.
	WinHttpSetTimeouts(session, 10000, 30000, 30000, 30000);
	HINTERNET connection = WinHttpConnect(session, host.c_str(), port, 0);
	if (!connection) {
		error = "WinHttpConnect failed: " + std::to_string(GetLastError());
		transport_failure = true;
		WinHttpCloseHandle(session);
		return false;
	}
	HINTERNET request_handle = WinHttpOpenRequest(connection, method.c_str(), path.c_str(), nullptr,
		WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE);
	if (!request_handle) {
		error = "WinHttpOpenRequest failed: " + std::to_string(GetLastError());
		transport_failure = true;
		WinHttpCloseHandle(connection);
		WinHttpCloseHandle(session);
		return false;
	}
	DWORD revocation_fallback_error = ERROR_SUCCESS;
	if (ignore_revocation_offline) {
		BOOL enabled = TRUE;
		if (!WinHttpSetOption(request_handle, WINHTTP_OPTION_IGNORE_CERT_REVOCATION_OFFLINE,
			&enabled, sizeof(enabled))) {
			revocation_fallback_error = GetLastError();
		}
	}
	DWORD secure_failure_flags = 0;
	if (WinHttpSetStatusCallback(request_handle, winhttp_status_callback,
		WINHTTP_CALLBACK_FLAG_SECURE_FAILURE, 0) == WINHTTP_INVALID_STATUS_CALLBACK) {
		error = "Could not enable TLS diagnostics: " + std::to_string(GetLastError());
		transport_failure = true;
		WinHttpCloseHandle(request_handle);
		WinHttpCloseHandle(connection);
		WinHttpCloseHandle(session);
		return false;
	}
	std::wstring headers = widen_utf8(extra_headers);
	if (!content_type.empty()) headers += L"Content-Type: " + widen_utf8(content_type) + L"\r\n";
	bool ok = WinHttpSendRequest(request_handle,
		headers.empty() ? WINHTTP_NO_ADDITIONAL_HEADERS : headers.c_str(),
		headers.empty() ? 0 : static_cast<DWORD>(headers.size()),
		body.empty() ? WINHTTP_NO_REQUEST_DATA : const_cast<char*>(body.data()),
		static_cast<DWORD>(body.size()), static_cast<DWORD>(body.size()),
		reinterpret_cast<DWORD_PTR>(&secure_failure_flags));
	DWORD request_error = ok ? ERROR_SUCCESS : GetLastError();
	if (ok && !WinHttpReceiveResponse(request_handle, nullptr)) {
		ok = false;
		request_error = GetLastError();
	}
	DWORD status_code = 0;
	if (ok) {
		DWORD size = sizeof(status_code);
		WinHttpQueryHeaders(request_handle,
			WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX,
			&status_code, &size, WINHTTP_NO_HEADER_INDEX);
	}
	if (ok) {
		response.clear();
		for (;;) {
			DWORD available = 0;
			if (!WinHttpQueryDataAvailable(request_handle, &available)) {
				ok = false;
				transport_failure = true;
				request_error = GetLastError();
				break;
			}
			if (available == 0) break;
			// Bounded: none of this project's calls ever need more than a small JSON body.
			if (response.size() + available > 65536) { ok = false; error = "response too large"; break; }
			std::vector<char> buffer(available);
			DWORD read = 0;
			if (!WinHttpReadData(request_handle, buffer.data(), available, &read)) {
				ok = false;
				transport_failure = true;
				request_error = GetLastError();
				break;
			}
			response.append(buffer.data(), read);
		}
	} else {
		transport_failure = true;
	}
	if (ok && error.empty() && status_code != 200) {
		ok = false;
		error = "server returned HTTP " + std::to_string(status_code);
	}
	if (!ok && request_error == ERROR_WINHTTP_SECURE_FAILURE) secure_channel_failure = true;
	if (!ok && error.empty()) {
		error = "request failed: " + std::to_string(request_error);
		if (request_error == ERROR_WINHTTP_SECURE_FAILURE)
			error += " (" + secure_failure_description(secure_failure_flags) + ")";
		if (ignore_revocation_offline && revocation_fallback_error != ERROR_SUCCESS)
			error += "; revocation-offline fallback unavailable: " + std::to_string(revocation_fallback_error);
	}
	WinHttpCloseHandle(request_handle);
	WinHttpCloseHandle(connection);
	WinHttpCloseHandle(session);
	return ok;
}

// Retries https_request_once up to two extra times (three attempts total)
// when a failure is transport-level (DNS/connect/TLS/timeout), since those
// are the kind a brief server restart or a flaky network link produces. A
// well-formed non-200 response (wrong password, banned account, etc.) is
// never retried, since retrying would not change the outcome.
inline bool https_request(const std::wstring& host, INTERNET_PORT port, const std::wstring& method,
	const std::wstring& path, const std::string& extra_headers, const std::string& content_type,
	const std::string& body, std::string& response, std::string& error) {
	const int max_attempts = 3;
	const DWORD retry_delays_ms[max_attempts - 1] = { 500, 1500 };
	bool every_prior_attempt_was_secure_failure = true;
	for (int attempt = 0; attempt < max_attempts; ++attempt) {
		bool transport_failure = false;
		bool secure_channel_failure = false;
		std::string attempt_error;
		// Only change TLS behavior on the very last attempt, and only once every
		// earlier attempt failed specifically with a secure-channel error. Besides
		// using the OS protocol defaults, tolerate an unreachable CRL endpoint;
		// CA trust, hostname, expiry, and positively revoked certificates remain
		// validated by WinHTTP.
		bool use_secure_failure_fallback = attempt == max_attempts - 1 && every_prior_attempt_was_secure_failure;
		bool force_tls12 = !use_secure_failure_fallback;
		bool ok = https_request_once(host, port, method, path, extra_headers, content_type, body, response,
			attempt_error, transport_failure, secure_channel_failure, force_tls12, use_secure_failure_fallback);
		every_prior_attempt_was_secure_failure = every_prior_attempt_was_secure_failure && secure_channel_failure;
		if (ok || !transport_failure || attempt == max_attempts - 1) {
			error = attempt_error;
			return ok;
		}
		Sleep(retry_delays_ms[attempt]);
	}
	return false;
}

inline bool https_get(const std::wstring& host, INTERNET_PORT port, const std::wstring& path,
	const std::string& extra_headers, std::string& response, std::string& error) {
	return https_request(host, port, L"GET", path, extra_headers, std::string(), std::string(), response, error);
}

inline bool https_post(const std::wstring& host, INTERNET_PORT port, const std::wstring& path,
	const std::string& extra_headers, const std::string& content_type, const std::string& body,
	std::string& response, std::string& error) {
	return https_request(host, port, L"POST", path, extra_headers, content_type, body, response, error);
}

} // namespace ticket_service
