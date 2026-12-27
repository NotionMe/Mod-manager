# Builds the portable Windows version: a ZIP with everything the app needs.
# Run it from the root of the repository.

param(
    [string]$Version = "dev"
)

Write-Host "Zenith - portable build" -ForegroundColor Cyan
Write-Host ""

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Host "Flutter is not on PATH." -ForegroundColor Red
    Write-Host "Install it from https://docs.flutter.dev/get-started/install/windows" -ForegroundColor Yellow
    exit 1
}

Write-Host "[1/3] Building the app..." -ForegroundColor Green
Set-Location -Path "mod_manager_flutter"
flutter build windows --release

if ($LASTEXITCODE -ne 0) {
    Write-Host "The build failed." -ForegroundColor Red
    Set-Location -Path ".."
    exit $LASTEXITCODE
}

Set-Location -Path ".."

Write-Host ""
Write-Host "[2/3] Collecting the files..." -ForegroundColor Green

$buildPath = "mod_manager_flutter\build\windows\x64\runner\Release"
$outputDir = "windows_installer\output"
$portableName = "zenith-$Version-windows-x64"
$portablePath = "$outputDir\$portableName"

if (-not (Test-Path $outputDir)) {
    New-Item -ItemType Directory -Path $outputDir | Out-Null
}

if (Test-Path $portablePath) {
    Remove-Item -Path $portablePath -Recurse -Force
}

New-Item -ItemType Directory -Path $portablePath | Out-Null
Copy-Item -Path "$buildPath\*" -Destination $portablePath -Recurse -Force
Copy-Item -Path "LICENSE" -Destination "$portablePath\LICENSE.txt"
Copy-Item -Path "THIRD_PARTY_NOTICES.md" -Destination $portablePath

$readmeContent = @"
Zenith $Version, portable version

Zenith is a mod manager for Zenless Zone Zero. It needs Windows 10 or later (x64).

To start it:

1. Extract this archive to any folder.
2. Run mod_manager_flutter.exe.

It does not need administrator rights. Only a mod library on a network folder
needs Windows' Developer Mode.

To remove it, delete this folder. Its settings are in %APPDATA%\zenith.

Help and source code: https://github.com/RalkeyOfficial/zenith
"@

Set-Content -Path "$portablePath\README.txt" -Value $readmeContent -Encoding UTF8

Write-Host ""
Write-Host "[3/3] Making the ZIP..." -ForegroundColor Green

$zipPath = "$outputDir\$portableName.zip"
if (Test-Path $zipPath) {
    Remove-Item -Path $zipPath -Force
}

Compress-Archive -Path $portablePath -DestinationPath $zipPath -CompressionLevel Optimal
Remove-Item -Path $portablePath -Recurse -Force

$zipSize = (Get-Item $zipPath).Length / 1MB

Write-Host ""
Write-Host "Done: $zipPath ($([math]::Round($zipSize, 2)) MB)" -ForegroundColor Green
