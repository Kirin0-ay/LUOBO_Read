; LUOBO Read Windows 安装程序模板（Inno Setup 6）
; 由 tools/build_release_packages.py 通过 /D 参数驱动编译：
;   ISCC.exe /DSourceDir=... /DOutputDir=... /DOutputBaseFilename=...
;             /DAppVariant=DirectML [/DUseChineseIsl=1] tools\installer.iss

#ifndef AppVersion
  #define AppVersion "2.0.0"
#endif
#ifndef AppVariant
  #define AppVariant "DirectML"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\release_staging\DirectML"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist\v" + AppVersion
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "LUOBO_Read-v" + AppVersion + "-windows-x64-" + AppVariant + "-setup"
#endif

#define AppName "LUOBO Read"
#define AppPublisher "LUOBO Read"
#define AppURL "https://github.com/Kirin0-ay/LUOBO_Read"
#define AppExeName "luobo_read.exe"

[Setup]
; 同一 AppId：DirectML 与 NVIDIA 版本互相升级/覆盖，不会产生两份卸载项。
AppId={{7C5B6E4A-3A2B-4D55-9B1E-6F0D8A9C2E11}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion} ({#AppVariant})
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/issues
AppUpdatesURL={#AppURL}/releases
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
VersionInfoProductVersion={#AppVersion}
VersionInfoDescription={#AppName} {#AppVariant} Installer
DefaultDirName={autopf}\LUOBO Read
DefaultGroupName=LUOBO Read
DisableProgramGroupPage=yes
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}
Compression=lzma2/normal
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
CloseApplications=yes
RestartApplications=no

#ifdef UseChineseIsl
[Languages]
; 简体中文语言文件随仓库放在 tools/ChineseSimplified.isl（来自 Inno Setup 官方翻译）
Name: "chinesesimplified"; MessagesFile: "ChineseSimplified.isl"
#else
[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
#endif

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式(&D)"; GroupDescription: "附加任务："; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{group}\使用说明"; Filename: "{app}\README.md"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "立即启动 {#AppName}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: filesandordirs; Name: "{app}\logs"
Type: filesandordirs; Name: "{app}\__pycache__"
Type: filesandordirs; Name: "{app}\server\__pycache__"
Type: filesandordirs; Name: "{app}\tools\__pycache__"
