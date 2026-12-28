;agra: package-windows.iss
; سكربت Inno Setup لبناء مثبت ويندوز (.exe) لبرنامج Our Download Manager.
; التشغيل: iscc scripts/package-windows.iss   (على جهاز ويندوز أو عبر GitHub Actions)

[Setup]
AppName=Our Download Manager
AppVersion=0.0.1
DefaultDirName={pf}\Our Download Manager
DefaultGroupName=Our Download Manager
OutputDir=dist
OutputBaseFilename=odm-windows-setup-0.0.1
Compression=lzma
SolidCompression=yes
PrivilegesRequired=admin

[Files]
Source: "mobile/flutter_app/build/windows/x64/runner/Release\*"; DestDir: "{app}"; Flags: ignoresubdirrecurse

[Icons]
Name: "{group}\Our Download Manager"; Filename: "{app}\odm_app.exe"

[Run]
Filename: "{app}\odm_app.exe"; Description: "تشغيل Our Download Manager"; Flags: nowait postinstall skipifsilent
