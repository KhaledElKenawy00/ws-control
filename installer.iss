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
; Required on Windows 10 for unpackaged apps using a WebView2 Fixed Version
; runtime >= 120 (App Container needs read+execute on the runtime folder),
; see https://learn.microsoft.com/microsoft-edge/webview2/concepts/distribution
Filename: "{sys}\icacls.exe"; Parameters: "\"{app}\webview2_runtime\" /grant *S-1-15-2-2:(OI)(CI)(RX)"; Flags: runhidden
Filename: "{sys}\icacls.exe"; Parameters: "\"{app}\webview2_runtime\" /grant *S-1-15-2-1:(OI)(CI)(RX)"; Flags: runhidden
Filename: "{app}\ws_contol_accounts.exe"; Description: "Launch WhatsApp Manager"; Flags: nowait postinstall skipifsilent
