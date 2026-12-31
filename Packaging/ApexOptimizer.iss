#ifndef StageDir
  #error StageDir must be supplied by Build-Release.ps1
#endif
#ifndef OutputPath
  #error OutputPath must be supplied by Build-Release.ps1
#endif
[Setup]
AppId={{638C0D54-B839-45C7-A942-1779D0CC3620}
AppName=APEX Optimizer - Development Preview
AppVersion=24.5.2
AppPublisher=APEX Optimizer
DefaultDirName={autopf}\ApexOptimizer-Development
UsePreviousAppDir=no
DisableDirPage=yes
DefaultGroupName=APEX Optimizer Development
PrivilegesRequired=admin
MinVersion=10.0
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputPath}
OutputBaseFilename=ApexOptimizer-Development-UNSIGNED
Compression=lzma2
SolidCompression=yes
Uninstallable=yes
CloseApplications=no
RestartApplications=no
InfoBeforeFile={#StageDir}\INSTALLATION.md
InfoAfterFile={#StageDir}\INSTALLATION.md
WizardStyle=modern
[Files]
; StageDir is a newly-created folder populated only from RuntimeManifest.json.
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: ignoreversion
[Icons]
Name: "{group}\APEX Optimizer Development"; Filename: "{app}\Run-APEX-OPTIMIZER.bat"; WorkingDir: "{app}"; Flags: runminimized
Name: "{commondesktop}\APEX Optimizer Development"; Filename: "{app}\Run-APEX-OPTIMIZER.bat"; WorkingDir: "{app}"; Flags: runminimized
Name: "{group}\Recovery instructions"; Filename: "{app}\INSTALLATION.md"
Name: "{group}\Uninstall APEX Optimizer Development"; Filename: "{uninstallexe}"
; No Run, Tasks or UninstallDelete sections. Recovery outside {app} is preserved.
