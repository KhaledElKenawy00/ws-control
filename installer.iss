[Setup]
AppName=WhatsApp Manager
AppVersion=1.0.0
DefaultDirName={pf}\WhatsApp Manager
DefaultGroupName=WhatsApp Manager
OutputDir=.\build\installer
OutputBaseFilename=WhatsAppManagerSetup
Compression=lzma
SolidCompression=yes

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\WhatsApp Manager"; Filename: "{app}\ws_contol_accounts.exe"
Name: "{commondesktop}\WhatsApp Manager"; Filename: "{app}\ws_contol_accounts.exe"

[Run]
Filename: "{app}\ws_contol_accounts.exe"; Description: "Launch WhatsApp Manager"; Flags: nowait postinstall skipifsilent
