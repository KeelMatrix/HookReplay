[CmdletBinding()]
param(
    [string] $RepositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\")).Path
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot '../build/Invoke-NestedPwsh.ps1')
$contractScript = Join-Path $RepositoryRoot "scripts\Test-ChangelogContract.ps1"
$temporaryDirectory = Join-Path ([IO.Path]::GetTempPath()) ("hookreplay-changelog-contract-" + [Guid]::NewGuid().ToString("N"))

function Fail([string] $Message) {
    throw "Changelog contract tests failed: $Message"
}

function Assert-True([bool] $Condition, [string] $Message) {
    if (-not $Condition) {
        Fail $Message
    }
}

function Invoke-Contract {
    param(
        [Parameter(Mandatory)] [string] $Root,
        [Parameter(Mandatory)] [string] $Tag,
        [string] $ExpectedCommit = "",
        [string] $ExpectedPackageVersion = "1.2.3"
    )

    $arguments = @(
        "-NoProfile",
        "-File", $contractScript,
        "-Tag", $Tag,
        "-RepositoryRoot", $Root,
        "-ChangelogPath", (Join-Path $Root "CHANGELOG.md"),
        "-PackageVersionPath", (Join-Path $Root "Directory.Build.props"),
        "-VersionReferencePaths", (Join-Path $Root "README.md"),
        "-ExpectedPackageVersion", $ExpectedPackageVersion
    )
    if (-not [string]::IsNullOrWhiteSpace($ExpectedCommit)) {
        $arguments += @("-ExpectedCommit", $ExpectedCommit)
    }

    $output = @(Invoke-NestedPwsh @arguments 2>&1)
    return [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output = ($output -join [Environment]::NewLine).Trim()
    }
}

function Write-Fixture {
    param(
        [Parameter(Mandatory)] [string] $Root,
        [Parameter(Mandatory)] [string] $ReleaseHeading,
        [string] $PackageVersion = "1.2.3",
        [string] $InstallVersion = "1.2.3",
        [string] $InstallExample = "",
        [string] $UnreleasedHeading = "## [Unreleased]"
    )

    New-Item -ItemType Directory -Path $Root -Force | Out-Null
    $changelog = @"
# Changelog

$UnreleasedHeading

$ReleaseHeading

- Synthetic release notes.
"@
    $props = @"
<Project>
  <PropertyGroup>
    <Version Condition="'`$(Version)'==''">$PackageVersion</Version>
    <PackageVersion Condition="'`$(PackageVersion)'==''">`$(Version)</PackageVersion>
  </PropertyGroup>
</Project>
"@
    $readme = if ([string]::IsNullOrWhiteSpace($InstallExample)) {
        "dotnet add package KeelMatrix.HookReplay --version $InstallVersion`n"
    }
    else {
        $InstallExample
    }
    [IO.File]::WriteAllText((Join-Path $Root "CHANGELOG.md"), $changelog, [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $Root "Directory.Build.props"), $props, [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $Root "README.md"), $readme, [Text.UTF8Encoding]::new($false))
}

function Invoke-Native {
    param(
        [Parameter(Mandatory)] [string] $FilePath,
        [Parameter(Mandatory)] [string[]] $ArgumentList,
        [Parameter(Mandatory)] [string] $WorkingDirectory
    )

    Push-Location -LiteralPath $WorkingDirectory
    try {
        $output = @(& $FilePath @ArgumentList 2>&1)
        $exitCode = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }

    return [pscustomobject]@{
        ExitCode = $exitCode
        Output = ($output -join [Environment]::NewLine).Trim()
    }
}

New-Item -ItemType Directory -Path $temporaryDirectory -Force | Out-Null
try {
    $today = (Get-Date).ToUniversalTime().ToString("yyyy-MM-dd")

    $notesRoot = Join-Path $temporaryDirectory "release-notes"
    $heading = "## [1.2.3] - $today"
    $entry = "$heading`n`n### Changed`n`n* Raises the minimum JSON dependency."
    Write-Fixture $notesRoot $heading
    $notesPath = Join-Path $notesRoot "CHANGELOG.md"
    $invalidEntries = [ordered]@{
        'intro hard break' = "**DO NOT PUBLISH**  `nAwaiting sign-off.`n`n$entry"
        'hold before explanation' = "$entry`n* **DO NOT RELEASE**<br>Awaiting sign-off."
        'hard break in bullet' = "$entry`n* **Not yet released**  `n  Awaiting sign-off."
        'draft before break' = "$entry`n* **Draft**<br>Awaiting sign-off."
        'hold between breaks' = "$entry`n* Release status<br>**DO NOT PUBLISH**<br>Awaiting sign-off."
        'only paragraph on hold' = "$heading`n`n**Not yet released**  `nAwaiting sign-off."
        'split directive before break' = "$entry`n* Do not<BR />publish\`n  Awaiting sign-off."
        'release object' = "$entry`n* **DO NOT RELEASE 1.2.3**"
        'publication object' = "$entry`n* Do not publish **v1.2.3**."
        'wrapped object' = "$entry`n* Do not publish`n  v1.2.3 until approved."
        'block intro' = "<p>DO NOT RELEASE</p>`n`n$entry"
        'block hold' = "$entry`n`n<p><strong>DO NOT PUBLISH</strong></p>"
        'block duplicate' = "$entry`n`n<h2>[1.2.3] - Unreleased</h2>"
        'quoted dated duplicate' = "$entry`n`n> <h2>[1.2.3] - $today</h2>"
        'quoted heading before hold' = "$entry`n`n> ## Notice`n`n* DO NOT RELEASE"
        'block duplicate after prior entry' = "$entry`n`n## [1.2.2] - $today`n`n<h2><em>[1.2.3]</em> - $today</h2>"
        'adjacent paragraphs' = "$entry`n`n<p>DO NOT RELEASE</p><p>Awaiting sign-off.</p>"
        'break in block' = "$entry`n`n<p>Do not publish <em>v1.2.3</em><br>Awaiting sign-off.</p>"
        'ambiguous block' = "$entry`n`n<p>DO NOT RELEASE"
        'conditional hold' = "$entry`n* Do not **release** until the notes are final."
        'status sentence' = "$entry`n* This version is not yet published."
        'wrapped continuation' = "$entry`n  **DO NOT**<br>RELEASE"
        'status after note' = "$heading`n`n* Fixes JSON`n  **Not yet released**"
        'status only' = "$heading`n`n* Status: Final"
        'hold heading' = "$entry`n`n## **Do not publish**"
        'draft status' = "$entry`n* Status: Draft"
        'planned' = "$entry`n* Planned"
        'hold' = "$entry`n* DO NOT PUBLISH."
        'marked status' = "$entry`n* **Not yet released**"
        'heading suffix' = "$heading - DO NOT RELEASE`n`n* Updates JSON."
        'intro hold' = "**DO NOT RELEASE**`n`n$entry"
        'empty' = $heading
        'comment only' = "$heading`n`n### Changed`n`n* <!-- waiting for notes -->"
        'duplicate' = "$entry`n`n$entry"
        'formatted duplicate' = "$entry`n`n## **[1.2.3]** - Unreleased"
        'linked duplicate' = "$entry`n`n## [1.2.3](release) - $today"
        'hidden' = "<!--`n$entry`n-->"
        'fenced' = "~~~text`n$entry`n~~~"
        'code only' = "$heading`n`n~~~`nExample`n~~~"
        'wrapped status' = "$entry`n* **Not** yet`n  published."
        'wrapped directive' = "**Do not**`n_release_.`n`n$entry"
        'split word' = "$entry`n* **Unre**leased"
        'formatted label' = "$entry`n* **Release status**: _On hold_"
        'bare bullet' = "$heading`n`n*"
        'placeholder' = "$heading`n`n* TODO"
        'no changes' = "$heading`n`n* None."
        'pending' = "$entry`n* TBD"
    }
    foreach ($case in $invalidEntries.GetEnumerator()) {
        [IO.File]::WriteAllText($notesPath, "# Changelog`n`n$($case.Value)`n`n## [1.2.2] - $today`n`n* Earlier notes.")
        $result = Invoke-Contract $notesRoot "v1.2.3"
        Assert-True ($result.ExitCode -ne 0 -and $result.Output -match 'Changelog\s+contract\s+failed') "Expected rejection of $($case.Key). $($result.Output)"
    }

    $validNotes = @"
# Changelog

## [Unreleased]

$entry

### Fixed

* Fixed a crash when a draft request contains a planned retry.
* Do not publish credentials in shared examples.
* Do not publish
  credentials in examples.
* Do not release 1.2.30.
* Draft requests can include a planned retry.

<p>Do not <strong>publish</strong> credentials in examples.</p>

<!-- <p>DO NOT RELEASE</p> -->

<pre><code>Do not release.</code></pre>

~~~text
Do not publish.
~~~

## [1.2.2] - $today

* Status: Draft

<p>DO NOT RELEASE</p>
"@
    [IO.File]::WriteAllText($notesPath, $validNotes)
    $result = Invoke-Contract $notesRoot "v1.2.3"
    Assert-True ($result.ExitCode -eq 0) "Ordinary prose and earlier releases must not block final notes. $($result.Output)"

    $plannedRoot = Join-Path $temporaryDirectory "planned"
    Write-Fixture $plannedRoot "## [1.2.3] - Planned (not yet published)"
    $result = Invoke-Contract $plannedRoot "v1.2.3"
    Assert-True ($result.ExitCode -ne 0) "A Planned target version must fail the publication gate. Output: $($result.Output)"

    $nestedRoot = Join-Path $temporaryDirectory "nested-unreleased"
    Write-Fixture $nestedRoot "## [1.2.3] - $today" -UnreleasedHeading "# [Unreleased]"
    $result = Invoke-Contract $nestedRoot "v1.2.3"
    Assert-True ($result.ExitCode -ne 0) "A target nested under Unreleased must fail the publication gate. Output: $($result.Output)"

    $invalidDateRoot = Join-Path $temporaryDirectory "invalid-date"
    Write-Fixture $invalidDateRoot "## [1.2.3] - 2026-99-99"
    $result = Invoke-Contract $invalidDateRoot "v1.2.3"
    Assert-True ($result.ExitCode -ne 0) "An invalid release date must fail the publication gate. Output: $($result.Output)"

    $futureDateRoot = Join-Path $temporaryDirectory "future-date"
    $tomorrow = (Get-Date).ToUniversalTime().Date.AddDays(1).ToString("yyyy-MM-dd")
    Write-Fixture $futureDateRoot "## [1.2.3] - $tomorrow"
    $result = Invoke-Contract $futureDateRoot "v1.2.3"
    Assert-True ($result.ExitCode -ne 0) "A future release date must fail the publication gate. Output: $($result.Output)"

    $finalizedRoot = Join-Path $temporaryDirectory "finalized"
    $consistentInstallExample = @'
dotnet add package KeelMatrix.HookReplay \
  --version 1.2.3
'@
    Write-Fixture $finalizedRoot "## [1.2.3] - $today" -InstallExample $consistentInstallExample
    $result = Invoke-Contract $finalizedRoot "v1.2.3"
    Assert-True ($result.ExitCode -eq 0) "A finalized target with consistent multiline package and install metadata must pass. Output: $($result.Output)"

    foreach ($quote in @([char]34, [char]39, [char]96)) {
        $quotedVersion = [string]$quote + "1.2.3" + [string]$quote
        $quotedRoot = Join-Path $temporaryDirectory ("quoted-install-" + [int]$quote)
        $quotedInstallExample = "dotnet add package KeelMatrix.HookReplay --version $quotedVersion`n"
        Write-Fixture $quotedRoot "## [1.2.3] - $today" -InstallExample $quotedInstallExample
        $result = Invoke-Contract $quotedRoot "v1.2.3"
        Assert-True ($result.ExitCode -eq 0) "A quoted install example using quote code $([int]$quote) must pass. Output: $($result.Output)"

        $quotedMismatchRoot = Join-Path $temporaryDirectory ("quoted-install-mismatch-" + [int]$quote)
        $quotedMismatchExample = "dotnet add package KeelMatrix.HookReplay --version $([string]$quote)1.2.4$([string]$quote)`n"
        Write-Fixture $quotedMismatchRoot "## [1.2.3] - $today" -InstallExample $quotedMismatchExample
        $result = Invoke-Contract $quotedMismatchRoot "v1.2.3"
        Assert-True ($result.ExitCode -ne 0) "A quoted install-example/version mismatch using quote code $([int]$quote) must fail closed. Output: $($result.Output)"
    }

    $equalsInstallRoot = Join-Path $temporaryDirectory "equals-install"
    $equalsInstallExample = @'
dotnet add package KeelMatrix.HookReplay --version=1.2.3
'@
    Write-Fixture $equalsInstallRoot "## [1.2.3] - $today" -InstallExample $equalsInstallExample
    $result = Invoke-Contract $equalsInstallRoot "v1.2.3"
    Assert-True ($result.ExitCode -eq 0) "An equals-form install example with the release version must pass. Output: $($result.Output)"

    $singleLineEqualsMismatchRoot = Join-Path $temporaryDirectory "single-line-equals-install-mismatch"
    $singleLineEqualsMismatch = @'
dotnet add package KeelMatrix.HookReplay --version=0.2.0
'@
    Write-Fixture $singleLineEqualsMismatchRoot "## [0.1.0] - $today" "0.1.0" "0.1.0" $singleLineEqualsMismatch
    $result = Invoke-Contract $singleLineEqualsMismatchRoot "v0.1.0" -ExpectedPackageVersion "0.1.0"
    Assert-True ($result.ExitCode -ne 0) "A single-line equals-form install-example/version mismatch must fail closed. Output: $($result.Output)"

    $continuationEqualsMismatchRoot = Join-Path $temporaryDirectory "continuation-equals-install-mismatch"
    $continuationEqualsMismatch = @'
dotnet add package KeelMatrix.HookReplay \
  --version=0.2.0
'@
    Write-Fixture $continuationEqualsMismatchRoot "## [0.1.0] - $today" "0.1.0" "0.1.0" $continuationEqualsMismatch
    $result = Invoke-Contract $continuationEqualsMismatchRoot "v0.1.0" -ExpectedPackageVersion "0.1.0"
    Assert-True ($result.ExitCode -ne 0) "A continuation-line equals-form install-example/version mismatch must fail closed. Output: $($result.Output)"

    $changelogMismatchRoot = Join-Path $temporaryDirectory "changelog-mismatch"
    Write-Fixture $changelogMismatchRoot "## [1.2.4] - $today"
    $result = Invoke-Contract $changelogMismatchRoot "v1.2.3"
    Assert-True ($result.ExitCode -ne 0) "A changelog/tag version mismatch must fail closed. Output: $($result.Output)"

    $packageMismatchRoot = Join-Path $temporaryDirectory "package-mismatch"
    Write-Fixture $packageMismatchRoot "## [1.2.3] - $today" "1.2.4"
    $result = Invoke-Contract $packageMismatchRoot "v1.2.3"
    Assert-True ($result.ExitCode -ne 0) "A package/tag version mismatch must fail closed. Output: $($result.Output)"

    $installMismatchRoot = Join-Path $temporaryDirectory "install-mismatch"
    $mismatchedInstallExample = @'
dotnet add package KeelMatrix.HookReplay `
  --version 1.2.4
'@
    Write-Fixture $installMismatchRoot "## [1.2.3] - $today" -InstallExample $mismatchedInstallExample
    $result = Invoke-Contract $installMismatchRoot "v1.2.3"
    Assert-True ($result.ExitCode -ne 0) "A multiline install-example/version mismatch must fail closed. Output: $($result.Output)"

    $exactCommitRoot = Join-Path $temporaryDirectory "exact-commit"
    Write-Fixture $exactCommitRoot "## [1.2.3] - $today"
    $init = Invoke-Native "git" @("init", "--quiet", "--initial-branch=main") $exactCommitRoot
    Assert-True ($init.ExitCode -eq 0) "Could not initialize the exact-commit fixture. $($init.Output)"
    foreach ($setting in @(@("user.name", "KeelMatrix"), @("user.email", "keelmatrix@gmail.com"))) {
        $configured = Invoke-Native "git" @("config", $setting[0], $setting[1]) $exactCommitRoot
        Assert-True ($configured.ExitCode -eq 0) "Could not configure the exact-commit fixture. $($configured.Output)"
    }
    $added = Invoke-Native "git" @("add", "CHANGELOG.md", "Directory.Build.props", "README.md") $exactCommitRoot
    Assert-True ($added.ExitCode -eq 0) "Could not stage the exact-commit fixture. $($added.Output)"
    $firstCommitResult = Invoke-Native "git" @("commit", "--quiet", "-m", "Synthetic changelog contract fixture") $exactCommitRoot
    Assert-True ($firstCommitResult.ExitCode -eq 0) "Could not create the exact-commit fixture commit. $($firstCommitResult.Output)"
    $firstCommit = (Invoke-Native "git" @("rev-parse", "HEAD") $exactCommitRoot).Output.Trim()

    $committedNotes = Join-Path $exactCommitRoot "CHANGELOG.md"
    [IO.File]::AppendAllText($committedNotes, "`n* DO NOT RELEASE **v1.2.3**<br>Awaiting sign-off.`n")
    $result = Invoke-Contract $exactCommitRoot "v1.2.3" $firstCommit
    Assert-True ($result.ExitCode -eq 0) "A local hold must not change the committed final notes. Output: $($result.Output)"

    $added = Invoke-Native "git" @("add", "CHANGELOG.md") $exactCommitRoot
    Assert-True ($added.ExitCode -eq 0) "Could not stage the second exact-commit fixture revision. $($added.Output)"
    $secondCommitResult = Invoke-Native "git" @("commit", "--quiet", "-m", "Synthetic changelog contract revision") $exactCommitRoot
    Assert-True ($secondCommitResult.ExitCode -eq 0) "Could not create the second exact-commit fixture revision. $($secondCommitResult.Output)"
    $secondCommit = (Invoke-Native "git" @("rev-parse", "HEAD") $exactCommitRoot).Output.Trim()
    [IO.File]::WriteAllText($committedNotes, $entry)
    $result = Invoke-Contract $exactCommitRoot "v1.2.3" $secondCommit
    Assert-True ($result.ExitCode -ne 0 -and $result.Output -match 'unfinished') "Local notes must not override a committed hold. $($result.Output)"

    $result = Invoke-Contract $exactCommitRoot "v1.2.3" $firstCommit
    Assert-True ($result.ExitCode -ne 0 -and $result.Output -match 'checked-out') "A release check must reject a checked-out commit different from the expected release commit. Output: $($result.Output)"

    Write-Output "Changelog contract tests passed for visible final notes, holds, version consistency and the exact committed changelog."
}
finally {
    if (Test-Path -LiteralPath $temporaryDirectory) {
        Remove-Item -LiteralPath $temporaryDirectory -Recurse -Force
    }
}
