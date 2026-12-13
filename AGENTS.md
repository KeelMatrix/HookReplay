# HookReplay development guide

## Navigation

- Shipping code is in src/KeelMatrix.HookReplay/.
- Behavioral tests are in tests/KeelMatrix.HookReplay.Tests/.
- The public API baseline lives beside the shipping project.
- The package README lives beside the shipping project at src/KeelMatrix.HookReplay/README.md; the repository README remains the canonical repository overview.
- Package and smoke-test output belongs under artifacts/ and is ignored by git.

## Commands

- Restore: `dotnet restore KeelMatrix.HookReplay.sln --configfile NuGet.config`
- Format check: `dotnet format KeelMatrix.HookReplay.sln --verify-no-changes`
- Release build: `dotnet build KeelMatrix.HookReplay.sln -c Release --no-restore`
- Tests: `dotnet test KeelMatrix.HookReplay.sln -c Release --no-build`
- Package: `dotnet pack src/KeelMatrix.HookReplay/KeelMatrix.HookReplay.csproj -c Release --no-build --include-symbols --output artifacts/packages`
- Vulnerability check: `pwsh -NoProfile -File scripts/CheckVulnerabilities.ps1` (audits direct and transitive packages and fails closed)
- Local tests: `dotnet test KeelMatrix.HookReplay.sln -c Release` (the test assembly enforces non-production telemetry suppression)
- Package-consumer smoke: `pwsh -NoProfile -File tests/RunPackageConsumerSmoke.ps1`
- Package inspection contract: `pwsh -NoProfile -File tests/VerifyPackageInspectionContract.ps1 -PackageDirectory artifacts/packages -Version 0.1.2`

Before creating a release tag, give the target version exactly one visible `## [X.Y.Z] - yyyy-MM-dd` heading in [CHANGELOG.md](CHANGELOG.md). Use a valid date no later than today in UTC. Include substantive release notes outside comments and code blocks. Resolve draft or hold notices in the introduction and target entry. A separate empty `## [Unreleased]` section is allowed.

The check reads a soft wrap as part of the same sentence. A Markdown hard break, `<br>` or paragraph boundary can end a hold notice. A notice can name the version with or without the `v` prefix. Simple HTML paragraphs and headings count as visible text. Use Markdown if the check cannot interpret a block of HTML.

Run the publication check on the exact commit you intend to tag.

```powershell
pwsh -NoProfile -File scripts/Test-ChangelogContract.ps1 -Tag vX.Y.Z -ExpectedPackageVersion X.Y.Z -ExpectedCommit (git rev-parse HEAD)
```

The check must pass after the changelog finalization is committed and pushed. Do not create the tag until the verified commit is the commit you intend to release.

## Invariants

- Replay never invokes the inner handler, including on a cassette miss.
- Cassettes are UTF-8, LF-terminated, versioned JSON with deterministic property and collection ordering.
- Sanitization happens before any cassette bytes are written.
- Request identity never persists raw authorization, cookie, token, or API-key values.
- Request and response bodies are bounded and only supported text, JSON, form, or empty content is accepted.
- The shipping API is equivalent on `net8.0` and `netstandard2.0`.
- Product runtime network behavior is limited to explicit Record mode and its configured transport. Release and package publication, when authorized, belong only in the tag-triggered release workflow; shipping code and tests do not publish artifacts.

## Validation strategy

Start with the smallest affected test, then run the test project, Release builds for both TFMs, package inspection, and a clean consumer smoke test using only the produced package feed. The normal local test command disables telemetry through repository test setup; CI and package smoke also set the shared suppression variable explicitly.

Changes should remain within the requested product surface. Update the API baseline when public members change and keep package contents free of local configuration, credentials, and temporary output.
