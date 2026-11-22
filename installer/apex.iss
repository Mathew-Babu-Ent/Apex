; Apex Financial OS & POS - Windows Desktop Installer (Inno Setup 6)
; Compiles the Release Flutter Windows build into a single signed installer: ApexSetup-<version>.exe
; Usage in CI or locally with Inno Setup:
;   iscc /DAppVersion=1.0.0 installer\apex.iss

#ifndef AppVersion
  #define AppVersion "1.1.1"
#endif

#define AppName "Apex Financial OS"
#define AppPublisher "Apex Financial Systems"
#define AppURL "https://github.com/apex-financial/apex"
#define AppExeName "Apex.exe"
#define BuildOutputDir "..\frontend\build\windows\x64\runner\Release"

[Setup]
AppId={{8E9F4A12-5C2D-49E1-B6D4-7A2F1C904E11}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
DefaultDirName={autopf}\ApexFinancialOS
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
OutputDir=output
OutputBaseFilename=ApexSetup-{#AppVersion}
SetupIconFile=..\frontend\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
RestartApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#BuildOutputDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(AppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
