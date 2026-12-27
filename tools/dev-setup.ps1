# Prepares the sandbox a development build of Zenith runs in: the sandbox folders, a portable XXMI Launcher
# and ZZMI inside it, then starts the launcher if it has never been set up. Run by hand from anywhere; running it
# again changes nothing that is already there.
#
#   powershell -ExecutionPolicy Bypass -File tools\dev-setup.ps1

$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 downloads many times slower while it draws a progress bar.
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

if (-not $env:APPDATA) { throw 'dev-setup: APPDATA is not set' }
$root = Join-Path $env:APPDATA 'zenith-dev'
$xxmi = Join-Path $root 'XXMI'
$launcher = Join-Path $xxmi 'Resources\Bin\XXMI Launcher.exe'

# Downloads the asset of GitHub repo $Repo's latest release whose name is like $Asset and unpacks it into $Dest.
function Get-LatestAsset([string]$Repo, [string]$Asset, [string]$Dest, [string]$Scratch) {
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -UseBasicParsing
    $match = $release.assets | Where-Object { $_.name -like $Asset } | Select-Object -First 1
    if (-not $match) { throw "dev-setup: no asset like $Asset in the latest release of $Repo" }
    Write-Host "Downloading $($match.browser_download_url)"
    $zip = Join-Path $Scratch 'download.zip'
    Invoke-WebRequest -Uri $match.browser_download_url -OutFile $zip -UseBasicParsing
    Expand-Archive -LiteralPath $zip -DestinationPath $Dest
    Remove-Item -LiteralPath $zip
}

foreach ($folder in 'app-data', 'library', 'XXMI') {
    New-Item -ItemType Directory -Force -Path (Join-Path $root $folder) | Out-Null
}
Write-Host "Sandbox: $root"

# Scratch space sits inside the root so finished folders move into place on the same disk.
$scratch = $null
try {
    if (Test-Path -LiteralPath $launcher -PathType Leaf) {
        Write-Host 'XXMI Launcher is already there, skipped.'
    } else {
        if (-not $scratch) { $scratch = (New-Item -ItemType Directory -Path (Join-Path $root ".dev-setup.$([guid]::NewGuid())")).FullName }
        $staged = Join-Path $scratch 'xxmi'
        Get-LatestAsset 'SpectrumQT/XXMI-Launcher' 'XXMI-Launcher-Portable-v*.zip' $staged $scratch
        if (-not (Test-Path -LiteralPath (Join-Path $staged 'Resources\Bin\XXMI Launcher.exe') -PathType Leaf)) {
            throw 'dev-setup: the XXMI Launcher download has no Resources\Bin\XXMI Launcher.exe at its top'
        }
        # The exe goes in last: it is what marks the launcher as there, so a run stopped partway is redone next time.
        $exe = Join-Path $scratch 'launcher.exe'
        Move-Item -LiteralPath (Join-Path $staged 'Resources\Bin\XXMI Launcher.exe') -Destination $exe
        foreach ($entry in Get-ChildItem -LiteralPath $staged -Force) {
            $target = Join-Path $xxmi $entry.Name
            if (Test-Path -LiteralPath $target) {
                Copy-Item -LiteralPath $entry.FullName -Destination $xxmi -Recurse -Force
            } else {
                Move-Item -LiteralPath $entry.FullName -Destination $target
            }
        }
        Move-Item -LiteralPath $exe -Destination $launcher
        Write-Host "XXMI Launcher unpacked into $xxmi"
    }

    # XXMI reads ZZMI's version from ZZMI\Core\ZZMI\main.ini and keeps no other record of it, so a package placed
    # here reads as installed and later updates go through the launcher as usual.
    $zzmi = Join-Path $xxmi 'ZZMI'
    if (Test-Path -LiteralPath $zzmi) {
        Write-Host 'ZZMI is already there, skipped.'
    } else {
        if (-not $scratch) { $scratch = (New-Item -ItemType Directory -Path (Join-Path $root ".dev-setup.$([guid]::NewGuid())")).FullName }
        $staged = Join-Path $scratch 'zzmi'
        Get-LatestAsset 'leotorrez/ZZMI-Package' 'ZZMI-PACKAGE-v*.zip' $staged $scratch
        if (-not ((Test-Path -LiteralPath (Join-Path $staged 'd3dx.ini') -PathType Leaf) -and
                  (Test-Path -LiteralPath (Join-Path $staged 'Core\ZZMI\main.ini') -PathType Leaf))) {
            throw 'dev-setup: the ZZMI download has no d3dx.ini and Core\ZZMI\main.ini at its top'
        }
        New-Item -ItemType Directory -Force -Path (Join-Path $staged 'Mods') | Out-Null
        Move-Item -LiteralPath $staged -Destination $zzmi
        Write-Host "ZZMI unpacked into $zzmi"
    }
} finally {
    if ($scratch) { Remove-Item -LiteralPath $scratch -Recurse -Force }
}

Write-Host ''
if (-not (Test-Path -LiteralPath (Join-Path $xxmi 'XXMI Launcher Config.json') -PathType Leaf)) {
    Write-Host 'Starting XXMI Launcher: set the game folder in it, so it fetches its own libraries into ZZMI.'
    Start-Process -FilePath $launcher -WorkingDirectory (Split-Path -Parent $launcher)
}
Write-Host 'From app\, run: flutter run -d windows'
