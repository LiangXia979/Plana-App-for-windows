# Ship the worker and the public starter library only. Never enumerate a user's Idea directory.
$planaWorkshopScripts = @(
    'worker.py', 'migrate.py', 'idea_store.py', 'idea_native.py',
    'constellation.py', 'constellation_clients.py', 'constellation_prompts.py', 'constellation_selection.py', 'constellation_scenes.py',
    'idea-engine.js', 'idea-library.cjs', 'manual_engine.cjs', 'constellation_engine.cjs'
)
$planaWorkshopFiles = $planaWorkshopScripts + 'materials.zip'

# Pinned Windows x64 distributions. Only these members may enter either package.
$planaPythonVersion = '3.14.11'
$planaNodeVersion = '24.24.0'
$planaPythonFiles = @(
    'pythonw.exe', 'python.exe', 'python314.dll', 'python3.dll', 'python314.zip',
    'vcruntime140.dll', 'vcruntime140_1.dll', 'LICENSE.txt',
    'pyexpat.pyd', 'select.pyd', 'unicodedata.pyd', 'winsound.pyd',
    '_asyncio.pyd', '_bz2.pyd', '_ctypes.pyd', '_decimal.pyd', '_elementtree.pyd',
    '_hashlib.pyd', '_lzma.pyd', '_multiprocessing.pyd', '_overlapped.pyd',
    '_queue.pyd', '_remote_debugging.pyd', '_socket.pyd', '_sqlite3.pyd', '_ssl.pyd',
    '_uuid.pyd', '_wmi.pyd', '_zoneinfo.pyd', '_zstd.pyd', 'libcrypto-3.dll',
    'libffi-8.dll', 'libssl-3.dll', 'libtommath.dll', 'sqlite3.dll'
)
$planaNodeFiles = @('node.exe', 'LICENSE')
$planaWorkshopRuntimeFiles = @(
    foreach ($name in ($planaPythonFiles + 'python314._pth')) { "tools/python/$name" }
    foreach ($name in $planaNodeFiles) { "tools/node/$name" }
)

# source-code.zip is also built from extracted source, where there is no Git index.
function Test-PlanaSourceFile([string]$RelativePath) {
    $path = $RelativePath.Replace('\', '/')
    if ($path -like 'windows/workshop/*') {
        $name = $path.Substring('windows/workshop/'.Length)
        return $name -eq 'README.md' -or $name -in $planaWorkshopFiles
    }
    if ($path -match '(^|/)(tool/local|ephemeral|__pycache__|external_oc|idea-workshop|codex-local|\.data-work)/') { return $false }
    if ($path -like '*.json') {
        return $path -in @(
            'assets/prompts/nai45.json', 'assets/prompts/nai5.json', 'assets/t5_tokenizer.json',
            'test/fixtures/autocomplete_parity.json', 'test/fixtures/drive_vault_v1.json'
        )
    }
    return $path -notmatch '(^|/)\.env(\.|$)|\.(log|pyc|json\.gz|hive|secure|zip)$'
}

function Get-PlanaRuntimeFiles([string]$ReleaseRoot) {
    $releasePath = [IO.Path]::GetFullPath($ReleaseRoot).TrimEnd('\', '/')
    foreach ($relative in @('.', 'data', 'tools', 'tools/idea', 'tools/python', 'tools/node')) {
        $directory = Join-Path $releasePath $relative
        if (Test-Path -LiteralPath $directory) {
            $item = Get-Item -LiteralPath $directory -Force
            if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Runtime directory must be an ordinary folder: $directory"
            }
        }
    }
    function Read-RuntimeEntry([string]$entryPath) {
        $entry = Get-Item -LiteralPath $entryPath -Force
        if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Runtime entry must not be a link: $entryPath"
        }
        if ($entry.PSIsContainer) {
            foreach ($child in Get-ChildItem -LiteralPath $entry.FullName -Force) {
                Read-RuntimeEntry $child.FullName
            }
        } else {
            $entry
        }
    }
    # Generated runtime only. In particular, never bundle output or old 作品
    # folder, user settings, credentials, logs or files added beside the EXE.
    Read-RuntimeEntry (Join-Path $releasePath 'plana_app_for_windows.exe')
    foreach ($dll in Get-ChildItem -LiteralPath $releasePath -Filter '*.dll' -File) {
        Read-RuntimeEntry $dll.FullName
    }
    foreach ($relative in @('native_assets.json', 'data/app.so', 'data/icudtl.dat', 'data/flutter_assets')) {
        $entryPath = Join-Path $releasePath $relative
        if (Test-Path -LiteralPath $entryPath) { Read-RuntimeEntry $entryPath }
    }
    foreach ($name in $planaWorkshopFiles) {
        $path = Join-Path $releasePath "tools/idea/$name"
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing workshop file: $name" }
        Read-RuntimeEntry $path
    }
    foreach ($relative in $planaWorkshopRuntimeFiles) {
        $path = Join-Path $releasePath $relative
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing workshop runtime: $relative" }
        Read-RuntimeEntry $path
    }
}
