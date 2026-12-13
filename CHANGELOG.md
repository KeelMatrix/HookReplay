# Changelog

All notable changes to HookReplay are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [0.1.2] - 2026-12-13

### Changed

* The .NET Standard 2.0 build raises the minimum `System.Text.Json` version from 10.0.12 to 10.0.16. The .NET 8 build still uses the runtime's JSON implementation by default.
* Both builds now accept `KeelMatrix.Telemetry` 0.1.x starting at 0.1.1 instead of requiring exactly 0.1.1.
* If you use HookReplay and QueryWatch together at 0.1.0, upgrade both to 0.1.2 in the same restore, including `KeelMatrix.QueryWatch.EfCore` if installed. Refresh any NuGet lock files.

## [0.1.1] - 2026-09-23

### Changed

* Updated the `KeelMatrix.Telemetry` dependency to `0.1.1` and refreshed the `System.Text.Json` dependency to `10.0.12`.

## [0.1.0] - 2026-09-15

### Added

* Record and replay `HttpClient` exchanges through an explicit `Record` or `Replay` mode, with Replay guaranteed never to fall back to the network.
* Deterministic, versioned JSON cassettes designed for stable use across Windows, Linux, and macOS.
* Request matching based on HTTP method, normalized URI, and supported-body fingerprint, with opt-in header matching and a custom matcher extension point.
* Secret-safe cassette persistence and sanitized mismatch diagnostics, including built-in protection for common credentials, tokens, cookies, sensitive HTTP data, and supported request and response bodies.
* Bounded handling of empty, text, JSON, and form content with clear failures for unsupported or oversized bodies.
* Sequential replay of repeated identical requests, with explicit support for distinguishing otherwise ambiguous requests through selected headers or custom matching.
* Support for `net8.0` and `netstandard2.0`.
* Activation and heartbeat telemetry requests through `KeelMatrix.Telemetry` after a persisted record or cassette replay; HookReplay-specific payloads exclude request, response, and cassette content.
