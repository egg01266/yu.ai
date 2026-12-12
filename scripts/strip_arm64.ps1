$ErrorActionPreference = "Stop"
$bt = "E:\ASDK\build-tools\36.0.0"
$root = "C:\Users\egg\Doubao\chats\2026-12-11\new-chat-4\flutter_app"
$srcApk = Join-Path $root "build\app\outputs\flutter-apk\app-release.apk"
$work = Join-Path $root "build\arm64"
$jks = Join-Path $root "android\app\keystore\aiyu.jks"
New-Item -ItemType Directory -Force -Path $work | Out-Null

$stripped = Join-Path $work "stripped.apk"
$aligned  = Join-Path $work "aligned.apk"
$final    = Join-Path $work "yu.ai-arm64-release.apk"

Copy-Item $srcApk $stripped -Force

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$zip = [System.IO.Compression.ZipFile]::Open($stripped, [System.IO.Compression.ZipArchiveMode]::Update)
$toDelete = @()
foreach ($e in $zip.Entries) {
    if ($e.FullName.StartsWith("lib/") -and -not $e.FullName.StartsWith("lib/arm64-v8a/")) {
        $toDelete += $e
    }
}
foreach ($e in $toDelete) { $e.Delete() }
$zip.Dispose()

& "$bt\zipalign.exe" -p -f 4 $stripped $aligned
if ($LASTEXITCODE -ne 0) { throw "zipalign failed" }

& "$bt\apksigner.bat" sign --ks $jks --ks-key-alias aiyu `
    --ks-pass pass:aiyu2026 --key-pass pass:aiyu2026 `
    --out $final $aligned
if ($LASTEXITCODE -ne 0) { throw "apksigner failed" }

Write-Output "== verify =="
& "$bt\apksigner.bat" verify --print-certs $final | Select-String "Signer|SHA-256"
& "$bt\aapt.exe" dump badging $final | Select-String "native-code|package:"

$z = [System.IO.Compression.ZipFile]::OpenRead($final)
$z.Entries | Where-Object { $_.FullName -like "lib/*" } | ForEach-Object { $_.FullName }
$z.Dispose()

Write-Output "== output =="
Get-ChildItem $final | Select-Object Name,Length
