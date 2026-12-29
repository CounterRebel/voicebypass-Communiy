# UT4 Convergence

Convergence is an unofficial Unreal Tournament 4 community project for voice
and related player features. It is linked to the separate [UT4 Community Launcher](https://github.com/CounterRebel/netcodeplus-launcher),
not the launcher itself. Neither project is affiliated with or endorsed by Epic
Games, Unreal Tournament, or Vivox.

The Convergence SDK replaces the discontinued Vivox voice service with a
community relay. It also provides an in-game speaking overlay and supports the
standalone Convergence Friends List, with presence and joining friends' matches.
This is a temporary friends list until master server updates are available again.
The standalone client uses the community master server for account login; it
does not replace the game's native friends panel.

The launcher integration packages the voice SDK and speaking overlay DLLs. Its
Add-ons page also includes an optional Convergence Friends List using the
launcher's existing account, without the standalone client or its updater.
Enable voice before enabling the list; turning voice off also turns the list off.
The launcher opens the separate Convergence Friends List window after a voice
launch. It shows accepted friends, requests, and advertised match presence;
voice-only presence is not yet available through the launcher. Use Alt+Tab to
reach the window while playing. The launcher must stay open for the window's
session; when the launch setting is Close, it minimizes instead while friends
are enabled. To join an advertised joinable friend, start UT4, select the
friend, and choose Join Friend's Match. The launcher registers the join and
sends the command to the selected game window; this does not guarantee entry.
If the handoff fails or is interrupted, check the game before retrying.
Other launcher features, such as its server browser, belong to the separate
community launcher. The addon integration remains under development.

## Current status

The project has reached a working local-test stage and the latest pass includes
several critical usability fixes:

- The replacement `vivoxsdk_x64.dll` builds and loads in the UT4 Vivox plugin
  path.
- The bridge keeps the microphone muted until it joins a live game-server voice
  room. While connected, the Voice Chat checkbox and PTT/mute state control
  capture; leaving the server mutes the microphone again.
- UT4's **Voice Chat** checkbox remains the authoritative in-game global control.
  Clearing it stops outgoing capture and silences all incoming players; checking
  it again restarts audio without requiring a game restart.
- Match-room and team-color routing defaults to cooperative client-declared state.
  An optional authenticated observer mode verifies team membership against a
  live UT4 roster and fails closed for red/blue audio when no fresh roster exists;
  it is experimental and depends on an explicitly trusted, build-pinned memory
  snapshot reader.
- In-game per-player mute is supported through the Vivox-compatible request
  path; the participant-mute request now succeeds and suppresses only that
  player's playback locally.
- The relay supports channel membership, voice routing, participant departure
  handling, and authenticated session lifecycle management.
- The relay validates signed account tickets and uses per-account transport
  credentials; server signing and derivation keys remain server-side.
- Relay traffic is encrypted and tamper-protected with AES-256-GCM.
- Each direction uses separate keys and strictly increasing sequence numbers.
  Replayed or out-of-order frames are rejected.
- Audio capture, Opus encoding/decoding, playback, and relay integration have
  been tested through the project test targets.
- The security, socket integration, verified-routing, and observer transport
  tests are registered in the source CMake suite.
- Separate player and relay-host packages are available under
  `session-state/files/`.
- A relay host with a directly reachable TCP port is live, operated by the
  project author, and has been verified reachable for client testing.
- The client now renews both the game login and the voice relay ticket on
  every launch, fixing a bug where voice chat silently stopped working once
  the relay ticket expired (roughly every 6 hours).
- `voice-bans.txt` is also the Convergence ban authority. New Convergence
  enrollment is refused, and active games owned by the official Convergence
  launcher are closed after a signed-ticket status check; regular unmodified
  UT4 is unaffected and the player is directed to restore the original DLLs.
- The current standalone launch script no longer checks for updates, and the
  source installer rejects the legacy update command. Older distributed
  packages still contain the original updater and are not changed by a build.

This is still an experimental project. It has been tested with multiple
players over the real internet, but it has not yet completed a broad public
multiplayer test.

## Repository layout

- `stub_sdk/` - replacement Vivox-compatible DLL and SDK-facing behavior
- `relay/` - authenticated and encrypted voice relay
- `audio/` - capture, Opus codec, buffering, mixing, and playback code
- `abi-tests/` - ABI and layout investigation tools
- `session-state/files/gamer-client-package/` - player installation package
- `session-state/files/master-server-package/` - relay-host installation package
- `session-state/files/UT4-Voice-Client.zip` - packaged player files
- `session-state/files/UT4-Voice-Master-Server.zip` - packaged relay-host files

The detailed installation instructions are in the package `README.txt` files.

## Security model

The relay accepts a connection only after validating the client's signed,
account-bound ticket and completing the account-bound transport handshake.
Enrollment redeems a one-time UT4 exchange code, verifies the account with the
master server, signs a short-lived ticket, and provisions a per-account relay
transport credential. Relay frames use AES-256-GCM with direction-specific
keys, authenticated metadata, sequence numbers, tamper detection, and replay
rejection.

The relay and ticket signing keys are server-only secrets. Keep them in the
server's protected credential directory; never commit, publish, or distribute
them to clients. Clients receive only their own account-bound credential and
short-lived signed ticket through enrollment, stored locally with CurrentUser
DPAPI protection.

By default, team and match claims remain cooperative and are not verified by
the relay. Optional observer mode adds a separate authenticated listener and
accepts only a fresh roster sampled from a running UT4 client; red/blue audio is
rejected until that roster is available. This is an operator trust decision:
the memory reader is build-pinned but not an official game API, and updates may
invalidate its assumptions. Do not use either mode for confidential information.
See `relay\README.txt` for configuration and limitations.

### Access, abuse handling, and logging

- **Access**: open to any UT4 account that completes enrollment (a valid game
  login ticket); there is no separate allowlist or invite step.
- **Abuse handling**: enforcement is at the relay operator's discretion via
  `voice-bans.txt` (loaded by `relay/ban_list.h`). A banned account ID is
  refused at enrollment, and an active Convergence session for an
  already-connected banned account is closed after a signed-ticket status
  check; unmodified UT4 is unaffected.
- **Logging**: the relay writes a timestamped line per connect/disconnect
  (connection id, the UT4 account id, and display name) to stdout and, for
  the installed server, `C:\ProgramData\UT4VoiceServer\relay.log`. It does
  not log audio content. The automatic deployment clears server logs every 48
  hours by briefly restarting its scheduled services; operators needing longer
  retention should configure an external log sink.

## Building

On Windows, install Visual Studio 2026 with the Desktop development with C++
workload, the Windows SDK, and CMake. In an x64 developer PowerShell at the
repository root, build the proxy DLL, client helper, installer, relay, ticket
service, and optional observer client:

```powershell
cmake -S . -B build-source -A x64
cmake --build build-source --config Release
ctest --test-dir build-source -C Release --output-on-failure
```

Build the real-audio replacement SDK separately. CMake downloads Opus 1.5.2
from Xiph and checks the archive hash; the first configure needs internet
access.

Build an unsigned server deployment archive from the current source with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Build-VoiceServerPackage.ps1
```

This builds `relay_server.exe`, `ticket_service.exe`, and the optional
`observer_client.exe` from the same working tree; packages them with the
roster-snapshot and maintenance scripts; and writes source and binary hashes to
its manifest. It does not sign, publish, or deploy anything. Use the resulting
package only with the current account-bound client. The established
`Contabo-Relay.zip` and `Contabo-TicketService.zip` archives retain their
historical binaries for existing legacy deployments; those protocols do not
interoperate with the current account-bound client and must not be mixed with
this package.

```powershell
cmake -S stub_sdk -B build-sdk -A x64 `
  -DSTUB_CONNECTOR_CREATE_SUCCESS=ON -DSTUB_LOGIN_SUCCESS=ON `
  -DSTUB_GROUP_CREATE_SUCCESS=ON -DSTUB_SESSION_ADD_SUCCESS=ON `
  -DSTUB_TRANSMIT_ALL_SUCCESS=ON -DSTUB_PARTICIPANT_ADDED_SUCCESS=ON `
  -DSTUB_REAL_AUDIO=ON
cmake --build build-sdk --config Release
ctest --test-dir build-sdk -C Release --output-on-failure
```

The outputs are under `build-source\Release` and `build-sdk\Release`.
The legacy Vivox identification probe has been removed from the proxy build;
previously built archives and installed DLLs are not changed by this fix and
must not be treated as probe-free. Rebuild the payload before distributing it.
These builds do not use a binary packer. They compile the binaries; they do not
by themselves produce a usable installer package. The current installer still
requires the separately signed package described in `ticket_service\README.txt`.
The package builder uses CMake for the client executables as well as both DLLs;
CMake must be on PATH, or its full path can be supplied with
`-CMakeExecutable`. Publishing a trusted installer also requires the pinned
publisher signing certificate and private key. See `relay\README.txt` and
`stub_sdk\README.txt` for individual commands.

### Reproducible builds

Anyone can build the two integration DLLs from this source and compare the
resulting SHA-256 hashes against a release's signed manifest entry; no
pre-built binary needs to be trusted. The build is plain CMake + MSVC with no
packer, obfuscator, or post-link step, and the only external dependency
(Opus 1.5.2) is fetched by CMake and checked against a pinned hash before use.

The following toolchain is known to produce a working build and is a
reasonable baseline to match for a bit-for-bit comparison:

- Visual Studio 2026 (installer version `18.13.2`, `18.13.12514.329`), Desktop
  development with C++ workload
- Windows 10 SDK `10.0.26100.0`
- CMake `4.3.1` (the copy bundled with Visual Studio is sufficient)

Different compiler/SDK versions can still produce a correct, working DLL; they
are just not guaranteed to produce byte-identical output. Record the toolchain
versions used for any build whose hash is published in a signed manifest entry.

To build the two-DLL ZIP for the community launcher integration, run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Build-ConvergencePayload.ps1
```

This produces `build-convergence-payload\Convergence.zip` and prints the
SHA-256 hashes of the ZIP and both DLLs. The launcher accepts only the two
root-level DLLs in this archive; additional entries are rejected. The script
does not sign or publish a manifest itself. The launcher now verifies the
signed Convergence offer, including approved original Vivox DLL SHA-256 hashes;
an unknown original is rejected rather than replaced. A replacement DLL is
not accepted as its own original, even if its hash is mistakenly included in
that list. The launcher saves copies beside replaced DLLs as
`vivoxsdk_x64.dll.original` and, when an original exists,
`version.dll.original`. It also keeps a managed backup and refuses to overwrite
an existing `.original` file. Protected-folder installation and restore use the
launcher's safe elevation path, and the install/restore behavior is covered by
tests. Older installs retain their existing backup layout.

The signed-offer status check and voice-ticket renewal operation are guarded by
account and sign-in session identity. A signed, published `convergence` entry
is now available to the community launcher's Add-ons tab. A headless Windows
worker tracks a directly spawned game and renews its ticket after installation.
Voice launches require a UT4 sign-in in the community launcher; they do not
invoke the separately installed standalone client or its legacy updater.

The current relay and enrollment hostname is `voice.ut4convergence.com`;
operators must point its DNS to the server before installing the TLS-fronted
deployment. The updated community launcher uses its signed relay host/port
overrides ahead of `%LOCALAPPDATA%\UT4VoiceRelay\connection.ini` for that
launch, including custom explicit host spellings. Persisted configuration is
a fallback and is migrated from stale numeric/legacy values separately; a
valid launcher override is not rewritten. The standalone `voice_login`
presence and launch paths use the same precedence. Invalid endpoint values
stop initialization or presence queries. The account-bound client and server
must be deployed together: legacy manual-key clients or ticket-only server
packages do not interoperate with the current account-bound enrollment flow.

## Completion status

1. **Multi-player live voice verification — complete**
   A real multi-player, in-match voice test over the open internet completed
   with separate accounts and networks, covering PTT, per-player mute, and
   room/team scoping.

2. **Network-condition testing — complete**
   Firewall configuration, reconnect-after-drop behavior, NAT variety, key
   failures, mid-session channel changes, device selection, and long-running
   sessions have been tested.

3. **Support hardening — complete**
   Credential renewal, safe protected-folder installation and restore,
   end-to-end launch testing, deeper diagnostics, relay-failure recovery, and
   the `VIVOX_RELAY_KEY` rotation procedure are implemented. The community
   launcher also has a signed, published `convergence` manifest entry, so the
   Add-ons tab can offer Convergence to players.

4. **Production decisions — complete**
   The source is openly licensed (see [License](#license)); relay operation,
   access, abuse handling, and logging are documented above.

## License

This project is licensed under the [Apache License, Version 2.0](LICENSE).
The source is openly available in this repository: anyone can read it, build
it themselves with the toolchain above, and verify the resulting DLLs against
a signed manifest entry's published hashes. Vendored third-party code (e.g.
`third_party/MinHook`) keeps its own licence; see the respective directory.

## Contributing and access

Issues and pull requests are welcome. People who want to help test or improve
the system, or who have questions about the relay/security model, can also
reach the project author directly on Discord.

## Important note

This project is independent work and is not an official Epic Games or Vivox
release. It is intended to restore a practical voice-chat option for the UT4
community while the original service is unavailable.
