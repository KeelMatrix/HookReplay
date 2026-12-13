[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Tag,

    [string] $ChangelogPath = (Join-Path $PSScriptRoot "..\CHANGELOG.md"),

    [string] $PackageVersionPath = (Join-Path $PSScriptRoot "..\Directory.Build.props"),

    [AllowEmptyString()]
    [string] $ExpectedPackageVersion = "",

    [AllowEmptyString()]
    [string] $ExpectedCommit = "",

    [string] $RepositoryRoot = (Join-Path $PSScriptRoot ".."),

    [string] $PackageId = "KeelMatrix.HookReplay",

    [string[]] $VersionReferencePaths = @("README.md")
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot '../build/Invoke-NestedPwsh.ps1')

function Fail([string] $Message) {
    throw "Changelog contract failed: $Message"
}

function Resolve-ExistingPath([string] $Path, [string] $Description) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        Fail "$Description path must not be empty."
    }

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Fail "$Description '$Path' does not exist."
    }

    $resolved = Resolve-Path -LiteralPath $Path
    return [IO.Path]::GetFullPath($resolved.Path)
}

function Get-RepositoryRelativePath([string] $Path) {
    $relative = [IO.Path]::GetRelativePath($repositoryRoot, $Path).Replace([IO.Path]::DirectorySeparatorChar, "/")
    if ([IO.Path]::IsPathRooted($relative) -or $relative -eq ".." -or $relative.StartsWith("../", [StringComparison]::Ordinal)) {
        Fail "Path '$Path' must remain inside repository '$repositoryRoot'."
    }

    return $relative
}

function Invoke-Git([string[]] $Arguments) {
    $output = @(& git -C $repositoryRoot @Arguments 2>&1)
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        $details = ($output -join [Environment]::NewLine).Trim()
        if ([string]::IsNullOrWhiteSpace($details)) {
            $details = "no additional output"
        }
        Fail "git $($Arguments -join ' ') failed with exit code $exitCode ($details)."
    }

    return ($output -join [Environment]::NewLine).TrimEnd()
}

function Get-FileText([string] $Path, [string] $Description) {
    $fullPath = Resolve-ExistingPath $Path $Description
    if ([string]::IsNullOrWhiteSpace($ExpectedCommit)) {
        return [IO.File]::ReadAllText($fullPath)
    }

    $relativePath = Get-RepositoryRelativePath $fullPath
    $trackedPath = Invoke-Git @("ls-tree", "-r", "--name-only", $ExpectedCommit, "--", $relativePath)
    if ($trackedPath -cne $relativePath) {
        Fail "$Description '$relativePath' is not present at commit $ExpectedCommit."
    }

    return Invoke-Git @("show", "${ExpectedCommit}:$relativePath")
}

function Get-CanonicalVersion([string] $Value, [string] $Description) {
    $version = $Value.Trim()
    if ($version.Length -ge 2) {
        $openingQuote = $version[0]
        $closingQuote = $version[$version.Length - 1]
        if ($openingQuote -in @([char]34, [char]39, [char]96) -and $closingQuote -eq $openingQuote) {
            $version = $version.Substring(1, $version.Length - 2).Trim()
        }
    }

    $component = '(?:0|[1-9]\d{0,3}|[1-5]\d{4}|6[0-4]\d{3}|65[0-4]\d{2}|655[0-2]\d|6553[0-4])'
    if ($version -notmatch "^$component\.$component\.$component$") {
        Fail "$Description '$version' is not a canonical X.Y.Z release version."
    }

    return $version
}

function Get-DeclaredPackageVersion([string] $Text) {
    $packageVersionMatch = [regex]::Match($Text, '(?is)<PackageVersion\b[^>]*>(?<value>[^<]+)</PackageVersion>')
    $versionMatch = [regex]::Match($Text, '(?is)<Version\b[^>]*>(?<value>[^<]+)</Version>')
    if (-not $packageVersionMatch.Success -and -not $versionMatch.Success) {
        Fail "repository package metadata does not declare a Version or PackageVersion."
    }

    $candidate = if ($packageVersionMatch.Success) {
        $packageVersionMatch.Groups["value"].Value.Trim()
    }
    else {
        $versionMatch.Groups["value"].Value.Trim()
    }

    if ($candidate -match '^\$\((?<property>[A-Za-z][A-Za-z0-9_.-]*)\)$') {
        $propertyName = $Matches.property
        $propertyPattern = "(?is)<$([regex]::Escape($propertyName))\b[^>]*>(?<value>[^<]+)</$([regex]::Escape($propertyName))>"
        $propertyMatch = [regex]::Match($Text, $propertyPattern)
        if (-not $propertyMatch.Success) {
            Fail "repository package metadata references '$candidate' but does not declare '$propertyName'."
        }
        $candidate = $propertyMatch.Groups["value"].Value.Trim()
    }

    return Get-CanonicalVersion $candidate "Repository-declared package version"
}

function Get-ReleaseVersion([string] $ReleaseTag) {
    $versionScript = Join-Path $PSScriptRoot "GetReleaseVersion.ps1"
    $output = @(Invoke-NestedPwsh -NoProfile -File $versionScript -Tag $ReleaseTag 2>&1)
    if ($LASTEXITCODE -ne 0) {
        Fail "release tag '$ReleaseTag' is invalid."
    }

    return Get-CanonicalVersion (($output -join [Environment]::NewLine).Trim()) "Release tag version"
}

function Assert-ExactCommit([string] $Commit) {
    if ($Commit -notmatch '^[0-9a-fA-F]{40}$') {
        Fail "expected commit '$Commit' must be a full 40-character commit SHA."
    }

    $head = Invoke-Git @("rev-parse", "--verify", "HEAD^{commit}")
    if ($head -cne $Commit) {
        Fail "checked-out commit '$head' does not match expected release commit '$Commit'."
    }
}

function Assert-VersionReferences([string] $Text, [string] $Path, [string] $ReleaseVersion) {
    $escapedPackageId = [regex]::Escape($PackageId)
    $patterns = @(
        ('(?im)dotnet\s+add\s+package\s+' + $escapedPackageId + '[^\r\n]*?--version(?:\s+|=)(?<version>"[^"\r\n]*"|''[^''\r\n]*''|`[^`\r\n]*`|[^\s"''`<>]+)'),
        ('(?im)dotnet\s+add\s+package\s+' + $escapedPackageId + '[^\r\n]*(?:(?:\\|`)[ \t]*)?\r?\n[ \t]*--version(?:\s+|=)(?<version>"[^"\r\n]*"|''[^''\r\n]*''|`[^`\r\n]*`|[^\s"''`<>]+)'),
        ('(?im)PackageReference\s+Include\s*=\s*["'']' + $escapedPackageId + '["''][^\r\n]*?\bVersion\s*=\s*["''](?<version>[^"'']+)["'']')
    )

    foreach ($pattern in $patterns) {
        foreach ($match in [regex]::Matches($Text, $pattern)) {
            $referencedVersion = $match.Groups["version"].Value
            if ($referencedVersion -notmatch '^\$\(') {
                $canonicalReferencedVersion = Get-CanonicalVersion $referencedVersion "Version reference in '$Path'"
                if ($canonicalReferencedVersion -cne $ReleaseVersion) {
                    Fail "version reference in '$Path' uses '$canonicalReferencedVersion', expected '$ReleaseVersion'."
                }
            }
        }
    }
}

# Read the Markdown structure with PowerShell's bundled parser. Only visible
# text contributes to a heading or note, never link destinations or comments.
function Get-VisibleText($Inlines) {
    foreach ($inline in $Inlines) {
        if ($inline -is [Markdig.Syntax.Inlines.LiteralInline] -or
            $inline -is [Markdig.Syntax.Inlines.CodeInline]) {
            $inline.Content.ToString()
        }
        elseif ($inline -is [Markdig.Syntax.Inlines.HtmlEntityInline]) {
            $inline.Transcoded.ToString()
        }
        elseif ($inline -is [Markdig.Syntax.Inlines.LineBreakInline]) {
            # A soft wrap can start a status line, but only a hard break
            # (Unicode line separator) ends a statement before more text.
            if ($inline.IsHard) { [char]0x2028 } else { "`n" }
        }
        elseif ($inline -is [Markdig.Syntax.Inlines.HtmlInline] -and $inline.Tag -match '^<br(?:\s[^>]*)?/?>$') {
            [char]0x2028
        }
        elseif ($inline -is [Markdig.Syntax.Inlines.ContainerInline] -and
            -not ($inline -is [Markdig.Syntax.Inlines.LinkInline] -and $inline.IsImage)) {
            Get-VisibleText $inline
        }
    }
}

function Get-VisibleBlocks($Document) {
    foreach ($block in [Markdig.Syntax.MarkdownObjectExtensions]::Descendants($Document)) {
        $topLevel = $block.Parent -is [Markdig.Syntax.MarkdownDocument]
        if ($block -is [Markdig.Syntax.HeadingBlock] -or $block -is [Markdig.Syntax.ParagraphBlock]) {
            [pscustomobject]@{
                Text = ((Get-VisibleText $block.Inline) -join '').Trim()
                Level = [int]$block.Level
                TopLevel = $topLevel
            }
            continue
        }
        if ($block -isnot [Markdig.Syntax.HtmlBlock]) {
            continue
        }

        # Markdig leaves block HTML opaque. Read simple paragraphs and headings
        # separately so adjacent elements cannot hide a hold or duplicate.
        $html = $block.Lines.ToString() -replace '(?s)<!--.*?-->', ''
        $html = $html -replace '<br\s*>', '<br/>'
        try {
            $fragment = [System.Xml.Linq.XElement]::Parse("<root>$html</root>", 'PreserveWhitespace')
        }
        catch [System.Xml.XmlException] {
            [pscustomobject]@{ Unsupported = $true; Text = $html }
            continue
        }
        foreach ($node in $fragment.Nodes()) {
            if ($node -is [System.Xml.Linq.XText] -and [string]::IsNullOrWhiteSpace($node.Value)) {
                continue
            }
            $name = $node.Name.LocalName
            if ($name -in 'pre', 'code') {
                continue
            }
            if ($name -notmatch '^(p|div|h[1-6])$' -or
                ($node.Descendants() | Where-Object { $_.Name.LocalName -notin 'strong', 'em', 'b', 'i', 'a', 'span', 'code', 'br' })) {
                [pscustomobject]@{ Unsupported = $true; Text = $node.ToString() }
                continue
            }
            foreach ($break in @($node.Descendants() | Where-Object { $_.Name.LocalName -eq 'br' })) {
                $break.ReplaceWith([string][char]0x2028)
            }
            $level = if ($name -match '^h([1-6])$') { [int]$Matches[1] } else { 0 }
            [pscustomobject]@{ Text = $node.Value.Trim(); Level = $level; TopLevel = $topLevel }
        }
    }
}

function Test-Unfinished([string] $Text, [string] $Version) {
    # Match status statements and directives, not words like "draft" in prose.
    $status = 'draft|planned|unreleased|pre[-\s]?release|pending|(?:on\s+)?hold|coming\s+soon|not\s+(?:yet\s+)?(?:published|released)'
    $placeholder = 't\.?b\.?d|todo|to\s+be\s+determined|none|n/a|no\s+(?:changes|notes)'
    $label = '(?:release\s+|publication\s+)?status\s*[:=-]\s*|(?:this\s+|the\s+)?(?:version|release|package)\s+is\s+'
    $end = '(?=\s*(?:$|[\p{Zl}.!?:;,(\p{Pd}]))'
    $target = "(?:(?:this|the)\s+(?:version|package|release)|v?$([regex]::Escape($Version))(?![.\-+]\w))"
    return $Text -match "\bdo\s+not\s+(?:publish|release)(?:\s+$target)?(?:$end|\s+(?:yet|until|before)\b)" -or
        $Text -match "\b(?:$label)(?:$status|$placeholder)\b" -or
        $Text -match "(?:^|[\n\p{Zl}.!?:;\p{Pd}]\s*)(?:$status|$placeholder)$end"
}

function Get-FinalReleaseDate([string] $Text, [string] $Version) {
    $document = [Markdig.Markdown]::Parse($Text)
    $versionPattern = [regex]::Escape($Version)
    $date = $null
    $section = 'intro'
    $unreleasedParent = $false
    $hasNotes = $false

    foreach ($block in Get-VisibleBlocks $document) {
        $visible = $block.Text
        if ($block.Unsupported) {
            if ($section -ne 'other' -or $visible -match '<h[1-6]\b') {
                Fail "ambiguous HTML block in changelog. Use Markdown for release headings and notes."
            }
            continue
        }

        $heading = $block.Level -gt 0
        if ($heading -and $visible -match "^\[?v?$versionPattern(?![\d.])") {
            if ($date) {
                Fail "release version '$Version' must have exactly one changelog release heading."
            }
            if (-not $block.TopLevel -or $block.Level -ne 2 -or $unreleasedParent) {
                Fail "release version '$Version' must be a level-two heading outside Unreleased."
            }
            if ($visible -notmatch "^(?:\[$versionPattern\]|$versionPattern)\s*-\s*(?<date>\d{4}-\d{2}-\d{2})$") {
                Fail "release heading '$visible' must end with a release date in yyyy-MM-dd form."
            }
            $date = $Matches.date
            $section = 'target'
            continue
        }

        if ($heading -and $block.TopLevel) {
            if ($block.Level -eq 1) {
                $unreleasedParent = $visible -match '\bunreleased\b'
            }
            if ($block.Level -le 2 -and $visible -match '^\[?v?\d+\.\d+\.\d+\b') {
                $section = 'other'
            }
            if ($block.Level -le 2 -and $visible -match '^\[?Unreleased\]?$') {
                $section = 'intro'
                continue
            }
        }

        if ($section -eq 'other') {
            continue
        }
        if (Test-Unfinished $visible $Version) {
            Fail "release version '$Version' is marked as unfinished or on hold."
        }
        if ($heading -and $block.TopLevel -and $block.Level -le 2 -and $section -eq 'target') {
            $section = 'other'
        }
        if ($section -eq 'target' -and -not $heading -and $visible -match '\p{L}' -and
            $visible -notmatch '^(?:release\s+)?status\s*[:=-]\s*\w+\.?$') {
            $hasNotes = $true
        }
    }
    if (-not $date) {
        Fail "release version '$Version' is absent from the changelog as a release heading."
    }
    if (-not $hasNotes) {
        Fail "release version '$Version' must include visible release notes."
    }
    return $date
}

if (-not (Test-Path -LiteralPath $RepositoryRoot -PathType Container)) {
    Fail "Repository root '$RepositoryRoot' does not exist."
}
$repositoryRoot = [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $RepositoryRoot).Path)
$changelogPath = if ([IO.Path]::IsPathRooted($ChangelogPath)) {
    [IO.Path]::GetFullPath($ChangelogPath)
}
else {
    [IO.Path]::GetFullPath((Join-Path $repositoryRoot $ChangelogPath))
}
$packageVersionPath = if ([IO.Path]::IsPathRooted($PackageVersionPath)) {
    [IO.Path]::GetFullPath($PackageVersionPath)
}
else {
    [IO.Path]::GetFullPath((Join-Path $repositoryRoot $PackageVersionPath))
}

if (-not [string]::IsNullOrWhiteSpace($ExpectedCommit)) {
    $ExpectedCommit = $ExpectedCommit.Trim()
    Assert-ExactCommit $ExpectedCommit
}

$releaseVersion = Get-ReleaseVersion $Tag
$changelogText = Get-FileText $changelogPath "Changelog"
$packageVersionText = Get-FileText $packageVersionPath "Package version metadata"
$declaredPackageVersion = Get-DeclaredPackageVersion $packageVersionText

if (-not [string]::IsNullOrWhiteSpace($ExpectedPackageVersion)) {
    $expectedPackageVersion = Get-CanonicalVersion $ExpectedPackageVersion "Expected package version"
    if ($expectedPackageVersion -cne $releaseVersion) {
        Fail "expected package version '$expectedPackageVersion' does not match release tag version '$releaseVersion'."
    }
}

if ($declaredPackageVersion -cne $releaseVersion) {
    Fail "repository-declared package version '$declaredPackageVersion' does not match release tag version '$releaseVersion'."
}

$dateText = Get-FinalReleaseDate $changelogText $releaseVersion

[datetime] $releaseDate = [datetime]::MinValue
if (-not [datetime]::TryParseExact(
        $dateText,
        "yyyy-MM-dd",
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None,
        [ref] $releaseDate)) {
    Fail "release date '$dateText' is invalid."
}
if ($releaseDate.Date -gt [datetime]::UtcNow.Date) {
    Fail "release date '$dateText' is later than the current UTC date."
}

foreach ($referencePath in $VersionReferencePaths) {
    $referenceFullPath = if ([IO.Path]::IsPathRooted($referencePath)) {
        [IO.Path]::GetFullPath($referencePath)
    }
    else {
        [IO.Path]::GetFullPath((Join-Path $repositoryRoot $referencePath))
    }
    $referenceText = Get-FileText $referenceFullPath "Version reference"
    Assert-VersionReferences $referenceText $referencePath $releaseVersion
}

$commitDescription = if ([string]::IsNullOrWhiteSpace($ExpectedCommit)) { "working tree" } else { $ExpectedCommit }
Write-Output "Changelog contract passed for $Tag ($releaseVersion) at commit $commitDescription."
