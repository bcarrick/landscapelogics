<#
.SYNOPSIS
  Builds Landscape Logics for Windows (WinUI 3): the Studio page, the MCP connector, the app, and optionally the installer.

.DESCRIPTION
  Run from a Windows 10/11 machine or VM (PowerShell 7 or Windows PowerShell), in the repo:

      cd apps\winui
      .\build.ps1             # build and publish to apps\winui\publish\win-x64
      .\build.ps1 -Run        # ...then start Landscape Logics
      .\build.ps1 -Installer  # ...and make installer\Output\LandscapeLogics-Setup-<version>-x64.exe

  Needs: Node.js 22, the .NET 8 SDK (winget install Microsoft.DotNet.SDK.8), and for the ChatGPT/Claude connector
  Rust (winget install Rustlang.Rustup; skipped with a warning if missing). -Installer needs Inno Setup 6
  (winget install JRSoftware.InnoSetup). Visual Studio is not needed.
#>
param(
  [ValidateSet('x64', 'arm64')] [string]$Arch = 'x64',
  [switch]$Run,
  [switch]$Installer,
  [switch]$SkipWeb,
  [switch]$SkipConnector
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repo = Resolve-Path (Join-Path $here '..\..')
$rid = "win-$Arch"
$platform = if ($Arch -eq 'arm64') { 'ARM64' } else { 'x64' }
$publish = Join-Path $here "publish\$rid"

function Need($cmd, $hint) {
  if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { throw "$cmd was not found. $hint" }
}

Need dotnet 'Install the .NET 8 SDK: winget install Microsoft.DotNet.SDK.8'

if (-not $SkipWeb) {
  Need npm 'Install Node.js 22: winget install OpenJS.NodeJS.LTS'
  Write-Host '== Studio page (apps/winui/dist)' -ForegroundColor Cyan
  Push-Location $repo
  try {
    if (-not (Test-Path 'node_modules')) { npm ci; if ($LASTEXITCODE) { throw 'npm ci failed' } }
    npm run build -w '@landscapelogics/winui'; if ($LASTEXITCODE) { throw 'The Studio page did not build' }
  } finally { Pop-Location }
}

if (-not $SkipConnector) {
  if (Get-Command cargo -ErrorAction SilentlyContinue) {
    Write-Host '== landscapelogics-mcp.exe (ChatGPT, Claude and Codex connector)' -ForegroundColor Cyan
    cargo build --release --manifest-path (Join-Path $here 'mcp-helper\Cargo.toml')
    if ($LASTEXITCODE) { throw 'landscapelogics-mcp did not build' }
  } else {
    Write-Warning 'Rust is not installed, so landscapelogics-mcp.exe is left out (Assistants → Connect will not work). Install it with: winget install Rustlang.Rustup'
  }
}

Write-Host "== LandscapeLogics.exe ($rid)" -ForegroundColor Cyan
if (Test-Path $publish) { Remove-Item -Recurse -Force $publish }
dotnet publish (Join-Path $here 'LandscapeLogics.WinUI\LandscapeLogics.WinUI.csproj') -c Release -r $rid -p:Platform=$platform -o $publish
if ($LASTEXITCODE) { throw 'LandscapeLogics.WinUI did not build' }
if (-not (Test-Path (Join-Path $publish 'Web\index.html'))) { throw 'The build has no Web\index.html: run without -SkipWeb' }
Write-Host "Built: $publish\LandscapeLogics.exe" -ForegroundColor Green

if ($Installer) {
  $iscc = @(
    (Get-Command iscc -ErrorAction SilentlyContinue).Source,
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
  ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
  if (-not $iscc) { throw 'Inno Setup 6 was not found: winget install JRSoftware.InnoSetup' }
  $version = (Select-Xml -Path (Join-Path $here 'LandscapeLogics.WinUI\LandscapeLogics.WinUI.csproj') -XPath '//Version').Node.InnerText
  Write-Host "== Installer ($version)" -ForegroundColor Cyan
  & $iscc "/DAppVersion=$version" "/DArch=$Arch" "/DSourceDir=$publish" (Join-Path $here 'installer\LandscapeLogics.iss')
  if ($LASTEXITCODE) { throw 'The installer did not build' }
  Get-ChildItem (Join-Path $here 'installer\Output') | ForEach-Object { Write-Host "Installer: $($_.FullName)" -ForegroundColor Green }
}

if ($Run) { Start-Process (Join-Path $publish 'LandscapeLogics.exe') }
