#Requires -Version 5.1
[CmdletBinding()]
param([string]$BuildReport)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
if(-not $BuildReport){$BuildReport=Join-Path $root 'TestResults/build-latest.json'}
. (Join-Path $root 'Core.ps1')
$build=Get-Content -LiteralPath $BuildReport -Raw | ConvertFrom-Json
$manifest=Get-Content (Join-Path $root 'Packaging\RuntimeManifest.json') -Raw | ConvertFrom-Json
$results=New-Object 'Collections.Generic.List[object]'
function Assert([bool]$Value,[string]$Message='Assertion failed'){if(-not $Value){throw $Message}}
function Check([string]$Name,[scriptblock]$Body){try{& $Body;$results.Add(@{Name=$Name;Result='PASS'});Write-Host "PASS $Name"}catch{$results.Add(@{Name=$Name;Result='FAIL';Detail=$_.Exception.Message});Write-Host "FAIL $Name : $($_.Exception.Message)"}}
Check 'Portable files match the explicit manifest and every recorded source hash' {
 $expected=@($manifest.files)+@('INSTALLATION.md','SHA256.json')
 $actual=@(Get-ChildItem -LiteralPath $build.PortableDirectory -Force | ForEach-Object Name)
 Assert ((@($expected | Sort-Object) -join '|') -ceq (@($actual | Sort-Object) -join '|'))
 foreach($f in $build.RuntimeFiles){Assert ((Get-FileHash (Join-Path $build.PortableDirectory $f.Path) -Algorithm SHA256).Hash -ceq $f.SHA256)}
}
Check 'Package excludes private data, credentials, historical backups and development tools' {
 foreach($name in Get-ChildItem -LiteralPath $build.PortableDirectory -Force | ForEach-Object Name){Assert ($name -notmatch '(?i)backup|credential|\.git|^Tests$|^Packaging$|\.py$|\.pfx$|\.key$')}
}
Check 'Portable hash manifest covers exact runtime and installation instructions' {
 $hashes=Get-Content (Join-Path $build.PortableDirectory 'SHA256.json') -Raw | ConvertFrom-Json
 Assert ($hashes.Count -eq $build.RuntimeFiles.Count)
 foreach($f in $hashes){Assert ((Get-FileHash (Join-Path $build.PortableDirectory $f.Path) -Algorithm SHA256).Hash -ceq $f.SHA256)}
}
Check 'ZIP contains only verified flat entries with stable timestamps and exact bytes' {
 Add-Type -AssemblyName System.IO.Compression
 $stream=[IO.File]::OpenRead($build.PortableArchive);$zip=New-Object IO.Compression.ZipArchive($stream,[IO.Compression.ZipArchiveMode]::Read,$false)
 try {
  Assert ($zip.Entries.Count -eq $build.RuntimeFiles.Count+1)
  foreach($entry in $zip.Entries){
   Assert ($entry.FullName -eq $entry.Name -and $entry.LastWriteTime.Year -eq 2000)
   $input=$entry.Open();$sha=[Security.Cryptography.SHA256]::Create()
   try{$digest=([BitConverter]::ToString($sha.ComputeHash($input))).Replace('-','')}finally{$input.Dispose();$sha.Dispose()}
   Assert ($digest -ceq (Get-FileHash (Join-Path $build.PortableDirectory $entry.Name) -Algorithm SHA256).Hash)
  }
 }finally{$zip.Dispose();$stream.Dispose()}
}
Check 'Launcher uses a fixed Windows PowerShell STA host without policy overrides or elevation' {
 $bat=Get-Content (Join-Path $build.PortableDirectory 'Run-APEX-OPTIMIZER.bat') -Raw
 Assert ($bat -match 'System32\\WindowsPowerShell\\v1.0\\powershell.exe' -and $bat -match 'Sysnative' -and $bat -match '-STA')
 Assert ($bat -notmatch 'ExecutionPolicy|RunAs|pwsh.exe|python')
}
Check 'Portable launcher runs safely from paths with spaces and distinct user-style folders' {
 $fixture=Join-Path $root ('TestResults\Launcher paths '+[Guid]::NewGuid().ToString('N'))
 foreach($userFolder in @('User One','User Two')){
  $folder=Join-Path $fixture $userFolder;$null=[IO.Directory]::CreateDirectory($folder)
  [IO.File]::Copy((Join-Path $build.PortableDirectory 'Run-APEX-OPTIMIZER.bat'),(Join-Path $folder 'Run-APEX-OPTIMIZER.bat'))
  $inert="param([switch]`$ValidateOnly)`r`nif(-not `$ValidateOnly -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA' -or -not [Environment]::Is64BitProcess){exit 7}`r`nexit 0"
  [IO.File]::WriteAllText((Join-Path $folder 'APEX-OPTIMIZER.ps1'),$inert)
  $info=New-Object Diagnostics.ProcessStartInfo
  $info.FileName=$env:ComSpec;$info.Arguments='/d /s /c ""'+(Join-Path $folder 'Run-APEX-OPTIMIZER.bat')+'" --validate-only"'
  $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
  $launchProcess=[Diagnostics.Process]::Start($info)
  try {
   $text=$launchProcess.StandardOutput.ReadToEnd()+$launchProcess.StandardError.ReadToEnd()
   $launchProcess.WaitForExit()
   Assert ($launchProcess.ExitCode -eq 0) ('Inert launcher path failed: '+$text)
  } finally {$launchProcess.Dispose()}
 }
}
Check 'Inno installs protected code and shortcuts without automatic execution or recovery deletion' {
 $iss=Get-Content (Join-Path $root 'Packaging\ApexOptimizer.iss') -Raw
 Assert ($iss -match 'DefaultDirName=\{autopf\}' -and $iss -match 'PrivilegesRequired=admin')
 Assert ($iss -match '\{commondesktop\}' -and $iss -match '\{uninstallexe\}')
 Assert ($iss -notmatch '(?m)^\[(Run|UninstallRun|UninstallDelete|Registry)\]' -and $iss -notmatch 'ExecutionPolicy')
}
Check 'Installer is compiled and explicitly unsigned with expected SignTool rejection' {
 Assert ($build.Status -eq 'PASS' -and -not $build.ProductionReady -and $build.Signature -eq 'NotSigned')
 Assert ($build.SignTool.ExitCode -eq 1 -and (Get-Content $build.SignTool.Log -Raw) -match 'No signature found')
 Assert ((Get-FileHash $build.Installer -Algorithm SHA256).Hash -ceq $build.InstallerSHA256)
 Assert ((Get-FileHash $build.PortableArchive -Algorithm SHA256).Hash -ceq $build.PortableSHA256)
}
$failed=@($results | Where-Object Result -eq FAIL)
$report=@{Schema='nfb-packaging-tests-v1';Passed=($results.Count-$failed.Count);Failed=$failed.Count;HostVersion=$PSVersionTable.PSVersion.ToString();Scope='Read-only package/ZIP/signature checks and inert repository-local launcher fixtures. User-style folders are not different Windows tokens. No installation, uninstall, task or optimization mutation.';BuildReport=$BuildReport;Tests=$results.ToArray();SourceFingerprints=@(foreach($p in @('Run-APEX-OPTIMIZER.bat','Packaging/Build-Release.ps1','Packaging/ApexOptimizer.iss','Packaging/RuntimeManifest.json','Packaging/INSTALLATION.md','Tests/Test-Packaging.ps1')){@{Path=$p;SHA256=(Get-FileHash (Join-Path $root $p) -Algorithm SHA256).Hash}})}
$null=Write-AtomicJson (Join-Path $root 'TestResults/packaging-latest.json') $report
Write-Host "Packaging results: $($report.Passed) passed, $($report.Failed) failed"
if($failed.Count){exit 1}
