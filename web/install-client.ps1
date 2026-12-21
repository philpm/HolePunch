<# Install a published native client without requiring a Rust toolchain. #>
param(
    [string]$Version = '',
    [string]$Server = '',
    [string]$Archive = '',
    [string]$Checksum = '',
    [string]$InstallRoot = ''
)
$ErrorActionPreference = 'Stop'
$DefaultVersion = '__HOLEPUNCH_CLIENT_VERSION__'
if (-not $Version -and -not $DefaultVersion.StartsWith('__')) { $Version = $DefaultVersion }
if ($Version -notmatch '^v?([0-9]+\.[0-9]+\.[0-9]+(?:[-.][A-Za-z0-9.-]+)?)$') {
    throw 'Specify a valid release version with -Version.'
}
$Version = $Matches[1]
if ($Checksum -and -not $Archive) { throw '-Checksum requires -Archive.' }
if (-not $InstallRoot) { $InstallRoot = Join-Path $env:LOCALAPPDATA 'HolePunch\Client' }
$Architecture = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
if ($Architecture -ne 'AMD64') { throw 'Unsupported platform. The published Windows client requires x86-64.' }
$Target = 'x86_64-pc-windows-msvc'
$Name = "holepunch-selfhost-$Version-$Target"
$ClientDataArguments = @()
$ClientDataHint = ''
if (-not $env:HP_CLIENT_DATA -and -not $env:HP_CLIENT_TOKEN -and -not $env:HOME) {
    if (-not $env:USERPROFILE) { throw 'Set HP_CLIENT_DATA or HOME to a persistent client data directory.' }
    $ClientData = Join-Path $env:USERPROFILE '.holepunch'
    $ClientDataArguments = @('--data-dir', $ClientData)
    $ClientDataHint = " --data-dir `"$ClientData`""
}
$Work = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
$Stage = $null
$Lock = $null
New-Item -ItemType Directory -Path $Work | Out-Null
try {
    New-Item -ItemType Directory -Force -Path $InstallRoot | Out-Null
    $InstallRoot = (Resolve-Path -LiteralPath $InstallRoot).Path
    $Destination = Join-Path $InstallRoot "$Version-$Target"
    $LockPath = Join-Path $InstallRoot ".install-$Version-$Target.lock"
    try { New-Item -ItemType Directory -Path $LockPath -ErrorAction Stop | Out-Null }
    catch { throw "Another installation may be in progress: $LockPath" }
    $Lock = $LockPath
    $Client = Join-Path $Destination 'bin\holepunch-client.exe'
    $Rathole = Join-Path $Destination 'bin\rathole.exe'
    if (Test-Path -LiteralPath $Destination) {
        if (-not (Test-Path -LiteralPath $Client -PathType Leaf) -or -not (Test-Path -LiteralPath $Rathole -PathType Leaf)) {
            throw "Incomplete installation exists at $Destination; remove or move it first."
        }
        Write-Host "Using existing client at $Destination"
    } else {
        if (-not $Archive) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $Archive = Join-Path $Work "$Name.zip"
            $Checksum = "$Archive.sha256"
            $Base = "https://github.com/philpm/HolePunch/releases/download/v$Version"
            Write-Host "Downloading client release $Version for $Target..."
            try {
                Invoke-WebRequest -UseBasicParsing "$Base/$Name.zip" -OutFile $Archive
                Invoke-WebRequest -UseBasicParsing "$Base/$Name.zip.sha256" -OutFile $Checksum
            } catch { throw 'Release download failed. Check that the requested version and platform are published.' }
        } elseif (-not $Checksum) { $Checksum = "$Archive.sha256" }
        if (-not (Test-Path -LiteralPath $Archive -PathType Leaf) -or -not (Test-Path -LiteralPath $Checksum -PathType Leaf)) {
            throw 'The archive or checksum file does not exist.'
        }
        $ArchiveName = [IO.Path]::GetFileName($Archive)
        $Expected = @(Get-Content -LiteralPath $Checksum | ForEach-Object {
            if ($_ -match '^([0-9a-fA-F]{64})\s+\*?(.+)$' -and $Matches[2] -ceq $ArchiveName) { $Matches[1].ToLowerInvariant() }
        })
        # Windows PowerShell may inherit a module path without Get-FileHash.
        $Hasher = [System.Security.Cryptography.SHA256]::Create()
        try {
            $Stream = [IO.File]::OpenRead((Resolve-Path -LiteralPath $Archive).Path)
            try { $Actual = [BitConverter]::ToString($Hasher.ComputeHash($Stream)).Replace('-', '').ToLowerInvariant() }
            finally { $Stream.Dispose() }
        } finally { $Hasher.Dispose() }
        if ($Expected.Count -ne 1 -or $Actual -ne $Expected[0]) {
            throw 'Archive SHA256 verification failed.'
        }
        $Stage = Join-Path $InstallRoot ('.install-' + [Guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path (Join-Path $Stage 'bin') | Out-Null
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $Zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Archive).Path)
        try {
            foreach ($Binary in @('holepunch-client.exe', 'rathole.exe')) {
                $Member = "$Name/bin/$Binary"
                $Entries = @($Zip.Entries | Where-Object { $_.FullName -ceq $Member })
                if ($Entries.Count -ne 1 -or $Entries[0].Length -eq 0) { throw "Expected exactly one non-empty $Member in the archive." }
                $InputStream = $Entries[0].Open()
                try {
                    $OutputStream = [IO.File]::Open((Join-Path $Stage "bin\$Binary"), [IO.FileMode]::CreateNew)
                    try { $InputStream.CopyTo($OutputStream) } finally { $OutputStream.Dispose() }
                } finally { $InputStream.Dispose() }
            }
        } finally { $Zip.Dispose() }
        Move-Item -LiteralPath $Stage -Destination $Destination
        $Stage = $null
        Write-Host "Installed client and rathole in $Destination\bin"
    }
    Remove-Item -LiteralPath $Lock -Force
    $Lock = $null
    Write-Host "Client command: & `"$Client`"$ClientDataHint"
    if ($Server) {
        Write-Host 'Enter the one-time enrollment code from the web console when prompted.'
        & $Client @ClientDataArguments connect --server $Server
        if ($LASTEXITCODE -ne 0) { throw "Client exited with code $LASTEXITCODE." }
    } else {
        Write-Host 'Run the client with connect --server URL to enroll.'
    }
} finally {
    if ($Stage -and (Test-Path -LiteralPath $Stage)) { Remove-Item -LiteralPath $Stage -Recurse -Force }
    if ($Lock -and (Test-Path -LiteralPath $Lock)) { Remove-Item -LiteralPath $Lock -Force }
    Remove-Item -LiteralPath $Work -Recurse -Force
}
