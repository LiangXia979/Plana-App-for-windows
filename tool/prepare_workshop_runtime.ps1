# Build-time only. Neither Plana nor its installer downloads anything.
param(
    [string]$ToolsDirectory,
    [switch]$Offline,
    [switch]$Verify
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'windows_runtime_files.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem
$cache = Join-Path $PSScriptRoot 'local/workshop-runtime'
[IO.Directory]::CreateDirectory($cache) | Out-Null

function Get-WorkshopArchive([string]$Url, [string]$Sha256) {
    $path = Join-Path $cache ([IO.Path]::GetFileName($Url))
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) {
        if ($Offline -or $env:PLANA_WORKSHOP_OFFLINE -eq '1') {
            throw "Missing offline build dependency: $path. Run tool/prepare_workshop_runtime.ps1 once while online."
        }
        $temp = "$path.$([guid]::NewGuid().ToString('N')).download"
        try {
            Write-Host "Downloading $Url"
            Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $temp -TimeoutSec 180
            if ((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $Sha256) {
                throw "Download checksum mismatch: $Url"
            }
            Move-Item -LiteralPath $temp -Destination $path
        } finally {
            if (Test-Path -LiteralPath $temp -PathType Leaf) { Remove-Item -LiteralPath $temp }
        }
    }
    if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $Sha256) {
        throw "Invalid cached archive: $path. Replace it with the official file from $Url."
    }
    return $path
}

$python = Get-WorkshopArchive "https://www.python.org/ftp/python/$planaPythonVersion/python-$planaPythonVersion-embed-amd64.zip" '52b9775fe08eb7344068fb2ea161482cd78fdccbbe921603271cd60aaaec5964'
$node = Get-WorkshopArchive "https://nodejs.org/dist/v$planaNodeVersion/node-v$planaNodeVersion-win-x64.zip" '97cde0e6f2bfc44422cdb37ea507ca06f257b8bd70852ee532d44684e46561fc'
if (!$ToolsDirectory) { return }

function Install-WorkshopFiles([string]$Zip, [string]$Prefix, [string]$Folder, [string[]]$Members) {
    $destination = Join-Path $ToolsDirectory $Folder
    if (!$Verify) { [IO.Directory]::CreateDirectory($destination) | Out-Null }
    foreach ($directory in @($ToolsDirectory, $destination)) {
        if ((Get-Item -LiteralPath $directory -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Unexpected link: $directory"
        }
    }
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        foreach ($name in $Members) {
            $entry = $archive.GetEntry($Prefix + $name)
            if (!$entry) { throw "Missing $name in $Zip" }
            $target = Join-Path $destination $name
            if ($Verify) {
                $stream = $entry.Open()
                try { $expected = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
                finally { $stream.Dispose() }
                if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $expected) {
                    throw "Workshop runtime does not match the official archive: $target"
                }
            } else {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
            }
        }
    } finally { $archive.Dispose() }
}

Install-WorkshopFiles $python '' 'python' $planaPythonFiles
Install-WorkshopFiles $node "node-v$planaNodeVersion-win-x64/" 'node' $planaNodeFiles

# Keep the interpreter isolated from PYTHONHOME, user site packages and the CWD.
# The embeddable distribution does not implicitly import the script directory.
$pathFile = Join-Path $ToolsDirectory 'python/python314._pth'
$paths = "python314.zip`r`n.`r`n../idea`r`n"
if ($Verify) {
    if ([IO.File]::ReadAllText($pathFile) -cne $paths) { throw "Unexpected Python search path: $pathFile" }
} else {
    [IO.File]::WriteAllText($pathFile, $paths, [Text.Encoding]::ASCII)
}
Write-Host "Workshop: embedded CPython $planaPythonVersion and Node.js $planaNodeVersion (Windows x64)."
