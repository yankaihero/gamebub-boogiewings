@echo off
setlocal
title Boogie Wings ROM Converter (Game Bub)
set "BW_ARG=%~1"
set "BW_DIR=%~dp0"
set "BW_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText($env:BW_SELF); Invoke-Expression $s.Substring($s.IndexOf('#__PS' + '_START__'))"
set "EC=%errorlevel%"
echo.
if /i not "%~2"=="--nopause" pause
exit /b %EC%
#__PS_START__
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "  Boogie Wings (Euro v1.5) -> Game Bub .rom Tool  " -ForegroundColor Cyan
Write-Host "==================================================" -ForegroundColor Cyan

$zipPath = $null
if ($env:BW_ARG -and (Test-Path -LiteralPath $env:BW_ARG)) {
    $zipPath = (Resolve-Path -LiteralPath $env:BW_ARG).Path
} else {
    $dir = $env:BW_DIR
    $def = Join-Path $dir 'boogwing.zip'
    if (Test-Path -LiteralPath $def) {
        $zipPath = (Resolve-Path -LiteralPath $def).Path
    } else {
        $cand = Get-ChildItem -LiteralPath $dir -Filter '*.zip' -File |
                Where-Object { $_.Name -match 'boog' } | Select-Object -First 1
        if ($cand) { $zipPath = $cand.FullName }
    }
}

if (-not $zipPath) {
    Write-Host "[ERROR] boogwing.zip not found." -ForegroundColor Red
    Write-Host "Usage: Put MAME 'boogwing.zip' next to this .bat and double-click,"
    Write-Host "       or drag & drop 'boogwing.zip' onto this .bat file."
    exit 1
}

$outDir  = Split-Path -Parent $zipPath
$outPath = Join-Path $outDir 'boogwing.rom'
Write-Host "Input  : $zipPath"
Write-Host "Output : $outPath"
Write-Host ""

$zip = $null
$fs  = $null
$ok  = $false

try {
    $zip = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
    $entries = @{}
    foreach ($e in $zip.Entries) {
        if ($e.Name) {
            $entries[$e.Name.ToLowerInvariant()] = $e
        }
    }

    function Read-ZipBytes([string]$name) {
        $key = $name.ToLowerInvariant()
        if (-not $entries.ContainsKey($key)) {
            throw "Missing required ROM file inside zip: $name (need MAME 'boogwing.zip' Euro v1.5)"
        }
        $s  = $entries[$key].Open()
        $ms = New-Object System.IO.MemoryStream
        try {
            $s.CopyTo($ms)
            return ,$ms.ToArray()
        } finally {
            $s.Dispose()
            $ms.Dispose()
        }
    }

    function Interleave-16([byte[]]$loEven, [byte[]]$hiOdd) {
        $n   = $loEven.Length
        $buf = New-Object 'byte[]' ($n * 2)
        if ($null -eq $hiOdd) {
            for ($i = 0; $i -lt $n; $i++) {
                $buf[$i * 2] = $loEven[$i]
            }
        } else {
            if ($hiOdd.Length -ne $n) {
                throw "Size mismatch during 16-bit interleave ($n vs $($hiOdd.Length))"
            }
            for ($i = 0; $i -lt $n; $i++) {
                $idx = $i * 2
                $buf[$idx]     = $loEven[$i]
                $buf[$idx + 1] = $hiOdd[$i]
            }
        }
        return ,$buf
    }

    $fs = [System.IO.File]::Create($outPath)
    function Write-Bytes([byte[]]$b) {
        $fs.Write($b, 0, $b.Length)
    }

    Write-Host "[1/8] Packing Main CPU op_view (1 MB)..."
    $main0 = Interleave-16 (Read-ZipBytes 'kn_02-2.2e') (Read-ZipBytes 'kn_00-2.2b')
    $main1 = Interleave-16 (Read-ZipBytes 'kn_03-2.4e') (Read-ZipBytes 'kn_01-2.4b')
    Write-Bytes $main0
    Write-Bytes $main1

    Write-Host "[2/8] Packing Audio CPU ROM (64 KB)..."
    Write-Bytes (Read-ZipBytes 'km06.18p')

    Write-Host "[3/8] Packing Tiles1 text layer (128 KB)..."
    Write-Bytes (Interleave-16 (Read-ZipBytes 'km05.9e') (Read-ZipBytes 'km04.8e'))

    Write-Host "[4/8] Packing Tiles2 BG1 5bpp (3 MB)..."
    Write-Bytes (Read-ZipBytes 'mbd-00.8b')
    Write-Bytes (Read-ZipBytes 'mbd-01.9b')
    Write-Bytes (Interleave-16 (Read-ZipBytes 'mbd-02.10e') $null)

    Write-Host "[5/8] Packing Tiles3 FG0 + FG1 duplicate (4 MB)..."
    $t3a = Read-ZipBytes 'mbd-03.13b'
    $t3b = Read-ZipBytes 'mbd-04.14b'
    Write-Bytes $t3a; Write-Bytes $t3b
    Write-Bytes $t3a; Write-Bytes $t3b

    Write-Host "[6/8] Packing Sprites chip0 + chip1 (8 MB)..."
    Write-Bytes (Read-ZipBytes 'mbd-06.17b')
    Write-Bytes (Read-ZipBytes 'mbd-05.16b')
    Write-Bytes (Read-ZipBytes 'mbd-08.19b')
    Write-Bytes (Read-ZipBytes 'mbd-07.18b')

    Write-Host "[7/8] Packing OKI ADPCM samples (1 MB)..."
    Write-Bytes (Read-ZipBytes 'mbd-10.17p')
    Write-Bytes (Read-ZipBytes 'mbd-09.16p')

    Write-Host "[8/8] Packing Main CPU data_view (1 MB)..."
    Write-Bytes $main0
    Write-Bytes $main1

    $fs.Flush()
    $fs.Dispose()
    $fs = $null

    $actual = (Get-Item -LiteralPath $outPath).Length
    if ($actual -ne 19070976) {
        throw "Size check failed: got $actual bytes (expected 19070976 / 0x1230000)"
    }

    $ok = $true
    Write-Host ""
    Write-Host "[PASS] Done! boogwing.rom verified: $actual bytes (0x1230000)" -ForegroundColor Green
    Write-Host "Copy 'boogwing.rom' to your Game Bub SD card."
} catch {
    Write-Host ""
    Write-Host "[FAIL] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if ($null -ne $fs)  { $fs.Dispose() }
    if ($null -ne $zip) { $zip.Dispose() }
    if (-not $ok -and $outPath -and (Test-Path -LiteralPath $outPath)) {
        Remove-Item -LiteralPath $outPath -Force -ErrorAction SilentlyContinue
    }
}
