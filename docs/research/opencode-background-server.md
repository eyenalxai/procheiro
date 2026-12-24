# How OpenCode discovers and starts its background server

> **Do not use as source of truth.** Exploratory research findings only. Verify every claim against current code, pinned source, or primary documentation before relying on it.
>
> Historical note: this research was captured before PROCH-24/PROCH-25. Procheiro now ships one `procheiro` binary and clients auto-start `procheiro serve` as described in the current README; the three-binary descriptions and old repository paths below are retained only as research context.

Date: 2026-12-24
Status: answered

## Answer

OpenCode clients treat the background server as a discoverable local service rather than a required prerequisite. A client reads a private registration file in the XDG state directory (`opencode/service.json`, mode `0600`), probes the advertised URL at `GET /api/info`, and reuses the service only when it is ready and compatible. When no service is registered or reachable, the client starts a detached server process (`opencode serve --service`), waits for it to register and answer, and retries the same probe loop. If another client races it, both start attempts coexist briefly, the server-side singleton check rejects the loser, and both clients converge on the winner. Startup is silent unless a service must be started; the CLI prints `Starting background server...` once.

Procheiro's current architecture differs in two concrete ways:

- Procheiro has three binaries (`procheiro-daemon`, `procheiro-client`, `procheiro-picker`) while OpenCode has one client-facing command whose `serve` mode is the server; its client and server share the same binary.
- Procheiro's client and picker only call `connect()` on `$XDG_RUNTIME_DIR/procheiro/procheiro.sock`; on failure they report an unavailable-daemon error and never spawn the daemon. The picker's `connect_daemon` maps any connect failure to `Daemon unavailable — start procheiro-daemon` (`procheiro-picker/main.blood:7, 298-318`). The CLI's `execute_wire` passes `Connect` failures through `call_daemon` and exits with daemon-unavailable code 3 (`procheiro-client/runner.blood:112-125`, `procheiro-client/ipc.blood:59-90`).

Blood checkout at `/home/ulezot/Projects/other/blood` (commit `c6c40ac`, v0.0.19-era tree) provides the process primitives needed for the same pattern without C FFI: `std.sys.spawn_io` with `SpawnOptions.detached = true`, `std.sys.IoChild.detach`, `std.sys.Process.self_path`, and `std.sys.SpawnOptions` (`std/sys/process/capture.blood:375-421, 800-830`; `std/sys/process.blood:14-22`). Note the toolchain is Blood 0.0.19 per `blood --version`.

## Evidence

Evidence root for OpenCode: `/home/ulezot/Projects/other/opencode` at commit `a258b4aceb3fbf8db1320445545d0a7ebd911a4b`.

### Discovery and health probe

- Registration file lives at `${XDG_STATE_HOME:-~/.local/state}/opencode/service.json`; it carries `id`, `version`, `url`, `pid`, and optional `password` (`packages/client/src/service-probe.ts:38-45`; `packages/client/src/effect/service.ts:141-148`). Empty `XDG_STATE_HOME` is treated as unset, matching the XDG spec (`packages/client/src/service-probe.ts:38-42`).
- A client probes `GET /api/info` with Basic auth when a password is present. Ready maps to HTTP 2xx; HTTP 500 maps to failed; other non-404 statuses map to waiting; a 404 marks an incompatible health protocol; a body whose `pid` or `version` disagrees with the registration is discarded (`packages/client/src/service-probe.ts:52-94`; `packages/cli-rs/crates/service/src/probe.rs:85-135`).
- The server exposes `/api/info` even before routes are ready, returning 503 while starting/stopping, 500 on failed boot, and 200 once ready (`packages/server/src/process.ts:299-302, 336-350`).
- The client's `decide()` rule: reuse a ready compatible service; wait while pending; fail with a named error on incompatible/failed; replace only on an unmet version requirement (`packages/client/src/service-probe.ts:18-36`; `packages/cli-rs/crates/service/src/probe.rs:86-108`).
- Preferred resolution order in the native CLI: explicit `--server`, standalone mode, any ready compatible registration, otherwise `ensure` starts the background service (`packages/cli-rs/docs/architecture.md:73-90`; `packages/cli-rs/crates/service/src/connect.rs:163-238`).

### Starting when none is running

- `ensure()` loops: read registration, probe, reuse/wait/replace/fail, otherwise spawn a contender when no live contender owns the registration, then sleep 25 ms and retry until a 120 s wall-clock deadline (`packages/client/src/effect/service.ts:49-127`; `packages/client/src/service-timing.ts:19-28`; `packages/cli-rs/crates/service/src/ensure.rs:85-126`).
- Default service command is the same binary with `serve --service`: `["opencode", "serve", "--service"]` (`packages/client/src/effect/service.ts:61`; `packages/cli-rs/crates/service/src/ts_command.rs:112-116`).
- The spawned process is detached (`detached: true`), stdin/stdout ignored, stderr piped only to keep a bounded 8 KiB tail for startup error reporting, and unreferenced so the client can exit (`packages/client/src/service-contender.ts:13-70`; `packages/cli-rs/crates/service/src/spawn.rs:97-127`). On Unix the child runs in a new session via `setsid`, so terminal Ctrl+C does not reach it (`packages/cli-rs/crates/service/src/spawn.rs:109-127`).
- A small contender pool starts at most two attempts per ensure call, backoff starts at 5 s and doubles to 30 s after clean exits (losing races), and reports a startup failure once no attempt remains (`packages/client/src/service-contender.ts:72-133`; `packages/cli-rs/crates/service/src/ensure.rs:128-190`).
- Before spawning, the client announces once: `Starting background server...` for a missing service or `Restarting background server (version mismatch)...` for a version replacement (`packages/cli-rs/crates/cli/src/commands/default.rs:52-64`).
- The daemon discovers its own state through registration rather than a fixed port: server writes `service.json` atomically with mode `0600`, then polls it periodically and shuts down if another service has replaced the registration (`packages/cli/src/services/service-registration.ts:14-80`).
- Concurrent starts converge through the server's own incumbent check and bind retry: a second `serve --service` that finds a compatible incumbent exits immediately; if the chosen port is already in use it polls for the incumbent for up to 15 s and retries binding (`packages/cli/src/server-process.ts:63-78, 182-214`; `packages/cli-rs/crates/service/src/ensure.rs:151-190`).

### Client-side process primitives available in Blood

- `std.sys.Command` carries program, args, cwd, optional env, stdout/stderr stream routing, timeout budget (`std/sys.blood:8-23` in the Blood checkout).
- `std.sys.SpawnOptions` includes `detached: bool`, documented to use `POSIX_SPAWN_SETSID` so the child has no controlling terminal and can outlive the caller once released with `std.sys.IoChild.detach` (`std/sys.blood:8-21`; `std/sys/process/capture.blood:375-421`).
- `std.sys.IoChild.detach(move c)` returns `Ok(pid)` on POSIX without waiting; on POSIX an exited direct child stays a zombie until the caller exits unless reaped separately (`std/sys/process/capture.blood:800-830`).
- `std.sys.Process.self_path()` reports the running binary path, which allows locating a sibling `procheiro-daemon` next to the client (`std/sys/process/spawn.blood` docs; std symbol `std.sys.Process.self_path`).

## Conflicts

- The OpenCode repo contains both TypeScript (`packages/cli`, `packages/client`) and native Rust (`packages/cli-rs`) clients with parallel implementations of the same ensure/probe/pool behavior. They mostly agree; the native client adds version replacement only for the client's own channel and leaves unresponsive foreign services running instead of stopping them (`packages/cli-rs/docs/architecture.md:85-103`). The findings treat the shared algorithm as the pattern; either variant is consistent with auto-start on absence.

## Not found

- Procheiro does not currently have a daemon registration file or health endpoint beyond the Unix socket protocol; `/api/info` and the registration file are OpenCode-specific mechanisms. Procheiro can reuse its existing `Status` request over the Unix socket as its readiness probe, and its existing lock/socket cleanup as the singleton gate.
- Blood 0.0.19's exact `std.sys.spawn_io` detached API was verified against the local Blood checkout (`c6c40ac`), not against a separately installed compiler source tree; the installed compiler reports `blood 0.0.19`.

## References

- `/home/ulezot/Projects/other/opencode/packages/client/src/effect/service.ts` (service ensure loop and stop behavior)
- `/home/ulezot/Projects/other/opencode/packages/client/src/service-contender.ts` (detached contender spawn and pool)
- `/home/ulezot/Projects/other/opencode/packages/client/src/service-probe.ts` (registration path, probe, decision)
- `/home/ulezot/Projects/other/opencode/packages/client/src/service-timing.ts` (poll/deadline constants)
- `/home/ulezot/Projects/other/opencode/packages/cli/src/server-process.ts` and `packages/cli/src/services/service-registration.ts` (server singleton, registration ownership, bind retry)
- `/home/ulezot/Projects/other/opencode/packages/server/src/process.ts` (`/api/info` status semantics)
- `/home/ulezot/Projects/other/opencode/packages/cli-rs/crates/service/src/{connect,ensure,discover,probe,spawn}.rs` and `packages/cli-rs/docs/architecture.md` (native parity implementation)
- `/home/ulezot/Projects/other/blood/std/sys/process.blood` and `std/sys/process/capture.blood` (detached spawning primitives)
- `/home/ulezot/.local/share/opencode/worktree/97dfb9/neon-panda/procheiro-picker/main.blood:298-318` (current picker connect failure behavior)
- `/home/ulezot/.local/share/opencode/worktree/97dfb9/neon-panda/procheiro-client/runner.blood:112-125` and `ipc.blood:59-90` (current CLI call path)
