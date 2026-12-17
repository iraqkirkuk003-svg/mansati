; مثبّت نيكسا للويندوز (Inno Setup 6)
; ينصّب بمجلد المستخدم (بدون صلاحيات مدير) فالتحديث من داخل البرنامج يكدر يكتب فوگه،
; ويحط أيقونة بسطح المكتب وقائمة ابدأ. بيانات المستخدم بـ AppData\Roaming\com.nexa ما تنمس.
#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{B6A3F1E2-4C7D-4F0A-9E5B-2D8C1A7F6E30}
AppName=NEXA
AppVerName=NEXA {#AppVersion}
AppVersion={#AppVersion}
AppPublisher=Abbas
DefaultDirName={localappdata}\Programs\NEXA
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\out
OutputBaseFilename=NEXA-Setup-{#AppVersion}
SetupIconFile=brand\windows\app_icon.ico
UninstallDisplayIcon={app}\NEXA.exe
UninstallDisplayName=NEXA
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=force
RestartApplications=no

[InstallDelete]
; سجل تشخيص قديم من 0.3.33 ما نحتاجه
Type: files; Name: "{app}\pdf_trace.log"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autodesktop}\NEXA"; Filename: "{app}\NEXA.exe"; WorkingDir: "{app}"
Name: "{autoprograms}\NEXA"; Filename: "{app}\NEXA.exe"; WorkingDir: "{app}"

[Run]
Filename: "{app}\NEXA.exe"; Description: "Run NEXA"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent
