#Requires -Version 7
# Sync this Windows machine to repo state. Safe to re-run any time: links that
# are already right are not touched.
#
# The Windows counterpart of apply.sh, deliberately far smaller: Windows gets
# the agent and harness configuration, not the Unix shell environment. It
#   1. runs the same two linkers as apply.sh (scripts/link/link-dirs.sh and
#      link-files.sh) under Git Bash, so there is one link map
#      (scripts/link/_targets.sh) for every OS. On Windows they link
#      WINDOWS_REPO_DIRS only (the private repo). They check everything before
#      they change anything, and every link after;
#   2. runs the agents framework setup (~/agents/tools/setup): it sets
#      core.hooksPath, compiles AGENTS.md, creates the state directories,
#      applies the Codex overrides, and ends with its health check.
# It ends with "Done" and exit 0 only if all of that worked; anything missing
# (a repo, a tool, a right, a failed check) is an error that says what to do.
#
# ~/.codex/config.toml is written only when an override changes it. Quit the
# Codex app before such a run, or one of the two writes can be lost.
#
# Preconditions: ~/agents and ~/dotfiles-private cloned; Git for Windows or
# scoop's git (provides Git Bash); native symlinks (Developer Mode on, or an
# elevated shell); python3 and Go on PATH. Run from PowerShell 7:
#   & ~/dotfiles/scripts/apply-windows.ps1
$ErrorActionPreference = 'Stop'
# Exit codes are checked by hand below; a profile may have turned this on.
$PSNativeCommandUseErrorActionPreference = $false

function Write-Section([string]$Name) {
    Write-Host ""
    Write-Host ("=== [{0}] {1} ===" -f (Get-Date -Format 'HH:mm:ss'), $Name)
}

# Git Bash, not `bash`: on PATH that is usually WSL's C:\Windows\system32\bash.exe,
# which would run the linkers against the Linux home of the WSL distribution.
# `git --exec-path` is <git root>/mingw64/libexec/git-core for both the Git for
# Windows installer and scoop.
function Find-GitBash {
    $git = Get-Command git -ErrorAction SilentlyContinue
    if (-not $git) { throw "git not found on PATH; install Git for Windows (or scoop install git) first." }
    $execPath = (& git --exec-path).Trim()
    $root = Split-Path (Split-Path (Split-Path $execPath -Parent) -Parent) -Parent
    $bash = Join-Path $root 'bin\bash.exe'
    if (-not (Test-Path -LiteralPath $bash)) { throw "Git Bash not found at $bash (derived from git --exec-path $execPath)." }
    return $bash
}

# The python3 that comes first on PATH must run: the hooks call it by that name.
# On a machine without Python that is the Microsoft Store alias, which only
# prints an advert and exits non-zero.
function Find-Python {
    $python = Get-Command python3 -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $python) { throw "python3 not found on PATH. The agent hooks call it by that name; install a Python that provides it." }
    $version = & $python.Source --version 2>&1
    if ($LASTEXITCODE -ne 0 -or "$version" -notmatch '^Python 3\.') {
        throw ("python3 on PATH is $($python.Source), and it does not run (Microsoft Store alias?). " +
               "Install a Python that provides python3 and put it before that folder on PATH.")
    }
    return $python.Source
}

$linkDir = Join-Path $PSScriptRoot 'link'
$bash = Find-GitBash
$python = Find-Python
$agentsSetup = Join-Path $env:USERPROFILE 'agents\tools\setup'
if (-not (Test-Path -LiteralPath $agentsSetup -PathType Leaf)) {
    throw "$agentsSetup not found. Clone the agents repo to $(Join-Path $env:USERPROFILE 'agents') (or pull it), then re-run."
}

Write-Section "Symlinks"
$env:DOTFILES_UNATTENDED = '1'
try {
    foreach ($linker in 'link-dirs.sh', 'link-files.sh') {
        # Forward slashes: Git Bash takes C:/... paths as they are.
        & $bash (Join-Path $linkDir $linker).Replace('\', '/')
        if ($LASTEXITCODE -ne 0) { throw "$linker failed (exit $LASTEXITCODE); see its message above." }
    }
} finally {
    Remove-Item Env:DOTFILES_UNATTENDED
}

Write-Section "Agents framework setup"
& $python $agentsSetup
if ($LASTEXITCODE -ne 0) { throw "The agents framework setup failed (exit $LASTEXITCODE); see its messages above." }

Write-Section "Done"
