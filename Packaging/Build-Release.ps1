#Requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('Development','Production')][string]$Edition='Development',[string]$CompilerPath,[string]$SignToolPath)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
if ($Edition -eq 'Production') { throw 'Production release blocked: startup, authentication, hardware and installer lifecycle qualification are incomplete.' }
if (-not $CompilerPath) {
    $command=Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($command) { $CompilerPath=$command.Source }
    else {
        foreach ($candidate in @("$env:ProgramFiles\Inno Setup 7\ISCC.exe","${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe")) {
            if (Test-Path -LiteralPath $candidate) { $CompilerPath=$candidate; break }
        }
    }
}
if (-not $CompilerPath -or -not (Test-Path -LiteralPath $CompilerPath)) { throw 'Inno Setup compiler not found. Supply -CompilerPath.' }
$manifest=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'RuntimeManifest.json') -Raw | ConvertFrom-Json
. (Join-Path $root 'Core.ps1')
. (Join-Path $root 'Deployment.ps1')
if ((@($manifest.files | Sort-Object) -join '|') -cne (@(Get-NfbPayloadNames | Sort-Object) -join '|')) { throw 'Runtime manifest differs from the source-controlled payload allowlist.' }
if (@($manifest.files | Select-Object -Unique).Count -ne @($manifest.files).Count) { throw 'Duplicate runtime manifest entries' }
$build=Join-Path $root ('artifacts\Development builds\development-' + [Guid]::NewGuid().ToString('N'))
$stage=Join-Path $build 'portable'
[IO.Directory]::CreateDirectory($stage) | Out-Null
$hashes=@()
foreach ($relative in $manifest.files) {
    if ($relative -notmatch '^[A-Za-z0-9_-]+\.(ps1|bat)$') { throw "Disallowed runtime manifest path: $relative" }
    $source=Join-Path $root $relative
    if ((Get-Item -LiteralPath $source).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Release source cannot be a reparse point.' }
    $target=Join-Path $stage $relative
    Copy-Item -LiteralPath $source -Destination $target
    $sourceHash=(Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $sourceHash) { throw 'Release copy verification failed.' }
    $hashes+=[ordered]@{ Path=$relative; SHA256=$sourceHash }
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'INSTALLATION.md') -Destination $stage
$hashes+=[ordered]@{ Path='INSTALLATION.md'; SHA256=(Get-FileHash (Join-Path $stage 'INSTALLATION.md') -Algorithm SHA256).Hash }
$hashes | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $stage 'SHA256.json') -Encoding UTF8
$allowed=@($manifest.files)+@('INSTALLATION.md','SHA256.json')
foreach ($file in Get-ChildItem -LiteralPath $stage -Force) { if ($file.Name -notin $allowed) { throw "Unexpected release file: $($file.Name)" } }
# Launch an independent process from the staged portable package, outside the source root.
$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
Push-Location $stage
try {
    & $ps -NoLogo -NoProfile -STA -File (Join-Path $stage 'APEX-OPTIMIZER.ps1') -ValidateOnly
    if ($LASTEXITCODE -ne 0) { throw 'Portable load verification failed.' }
} finally { Pop-Location }
& $CompilerPath "/DStageDir=$stage" "/DOutputPath=$build" (Join-Path $PSScriptRoot 'ApexOptimizer.iss')
if ($LASTEXITCODE -ne 0) { throw 'Installer compilation failed.' }
$installer=Join-Path $build 'ApexOptimizer-Development-UNSIGNED.exe'
if (-not (Test-Path -LiteralPath $installer)) { throw 'Installer output missing.' }
$signature=(Get-AuthenticodeSignature -LiteralPath $installer).Status.ToString()
if ($signature -cne 'NotSigned') { throw 'The development installer must be explicitly unsigned.' }
if (-not $SignToolPath) {
    $sdk=Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $SignToolPath=(Get-ChildItem -LiteralPath $sdk -Directory | Sort-Object Name -Descending | ForEach-Object {Join-Path $_.FullName 'x64\signtool.exe'} | Where-Object {Test-Path -LiteralPath $_} | Select-Object -First 1)
}
if (-not $SignToolPath -or -not (Test-Path -LiteralPath $SignToolPath)) { throw 'Microsoft SignTool is required for the build verification report.' }
$oldPreference=$ErrorActionPreference
try {
    $ErrorActionPreference='Continue'
    $signOutput=& $SignToolPath verify /pa /all /v $installer 2>&1 | Out-String
    $signExit=$LASTEXITCODE
} finally {$ErrorActionPreference=$oldPreference}
if ($signExit -ne 1 -or $signOutput -notmatch 'No signature found') { throw 'SignTool did not produce the expected unsigned-artifact rejection.' }
[IO.File]::WriteAllText((Join-Path $build 'SIGNATURE_VERIFY.txt'),$signOutput)
# A stable archive order and timestamp make identical portable inputs reproducible.
Add-Type -AssemblyName System.IO.Compression
$zip=Join-Path $build 'ApexOptimizer-Development-Portable.zip'
$stream=New-Object IO.FileStream($zip,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
$archive=New-Object IO.Compression.ZipArchive($stream,[IO.Compression.ZipArchiveMode]::Create,$false)
try {
    foreach($file in Get-ChildItem -LiteralPath $stage -File | Sort-Object Name) {
        $entry=$archive.CreateEntry($file.Name,[IO.Compression.CompressionLevel]::Optimal)
        $entry.LastWriteTime=[DateTimeOffset]'2000-01-01T00:00:00Z'
        $input=[IO.File]::OpenRead($file.FullName); $output=$entry.Open()
        try {$input.CopyTo($output)} finally {$input.Dispose();$output.Dispose()}
    }
} finally {$archive.Dispose();$stream.Dispose()}
$report=[ordered]@{ Schema='nfb-build-evidence-v2'; Status='PASS'; Edition='Development'; ProductionReady=$false; GitRevision=(& git -C $root rev-parse HEAD | Out-String).Trim(); Installer=$installer; PortableDirectory=$stage; PortableArchive=$zip; Signature=$signature; SignTool=@{Path=$SignToolPath;ExitCode=$signExit;Expected='Unsigned artifact rejected';Log=(Join-Path $build 'SIGNATURE_VERIFY.txt')}; InstallerSHA256=(Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash; PortableSHA256=(Get-FileHash $zip -Algorithm SHA256).Hash; RuntimeFiles=$hashes; Reproducibility='Fixed payload and ZIP entry order/times; installer binary reproducibility not qualified'; SourceFingerprints=@(foreach($path in @('Packaging/Build-Release.ps1','Packaging/ApexOptimizer.iss','Packaging/RuntimeManifest.json','Packaging/INSTALLATION.md')){@{Path=$path;SHA256=(Get-FileHash (Join-Path $root $path) -Algorithm SHA256).Hash}}); Qualification='Compilation, allowlist, expected unsigned rejection and portable load only. Installer was not executed.' }
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $build 'BUILD_REPORT.json') -Encoding UTF8
$null = [IO.Directory]::CreateDirectory((Join-Path $root 'TestResults'))
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $root 'TestResults/build-latest.json') -Encoding UTF8
Write-Host "Development build: $build"
