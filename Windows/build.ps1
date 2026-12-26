# Build CodexWeekly.exe for Windows using the active virtual environment.

param(
    [string]$Name = "CodexWeekly"
)

$ErrorActionPreference = "Stop"
$SourcePath = Join-Path $PSScriptRoot "codex_weekly.py"
$VersionPath = Join-Path $PSScriptRoot "version_info.txt"
$IconPath = Join-Path $PSScriptRoot ".build/CodexWeekly.ico"
$AnalysisResources = Join-Path $PSScriptRoot "../Resources"
Set-Location -LiteralPath $PSScriptRoot

python -m PyInstaller --version | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "PyInstaller unavailable. Use mise run build to load locked build dependencies."
}

foreach ($Asset in @("analysis.html", "analysis-data.js", "analysis-ui.js", "analysis-cover.jpg", "AppIcon.png", "Mini/type.png", "Mini/type.json")) {
    if (-not (Test-Path -LiteralPath (Join-Path $AnalysisResources $Asset))) {
        throw "Missing shared resource $Asset. Keep Resources/ beside Windows/."
    }
}
foreach ($Theme in @("storm", "archive", "letter")) {
    if (-not (Test-Path -LiteralPath (Join-Path $AnalysisResources "Themes/$Theme.png"))) {
        throw "Missing card theme $Theme.png. Keep Resources/Themes/ beside Windows/."
    }
}

if (-not (Test-Path -LiteralPath ".build")) {
    New-Item -ItemType Directory -Path ".build" | Out-Null
}

python -c "from codex_weekly import create_tray_icon; create_tray_icon(1024).save(r'.build/CodexWeekly.ico', sizes=[(16,16),(24,24),(32,32),(48,48),(64,64),(128,128),(256,256)])"
if ($LASTEXITCODE -ne 0) {
    throw "Application icon generation failed."
}

python -m PyInstaller `
    --onefile `
    --windowed `
    --name $Name `
    --icon $IconPath `
    --add-data "$IconPath;." `
    --add-data "$(Join-Path $AnalysisResources 'AppIcon.png');Resources" `
    --add-data "$(Join-Path $AnalysisResources 'analysis.html');Resources" `
    --add-data "$(Join-Path $AnalysisResources 'analysis-data.js');Resources" `
    --add-data "$(Join-Path $AnalysisResources 'analysis-ui.js');Resources" `
    --add-data "$(Join-Path $AnalysisResources 'analysis-cover.jpg');Resources" `
    --add-data "$(Join-Path $AnalysisResources 'Themes');Resources/Themes" `
    --add-data "$(Join-Path $AnalysisResources 'Mini');Resources/Mini" `
    --version-file $VersionPath `
    --specpath ".build" `
    --workpath ".build/pyinstaller" `
    --distpath ".build/dist" `
    --clean `
    $SourcePath
if ($LASTEXITCODE -ne 0) {
    throw "CodexWeekly packaging failed."
}

# Only replace this executable after a successful build. Leave other deliveries intact.
New-Item -ItemType Directory -Path "dist" -Force | Out-Null
Move-Item -LiteralPath ".build/dist/$Name.exe" -Destination "dist/$Name.exe" -Force
Write-Host "Built: dist/$Name.exe"
