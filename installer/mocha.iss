#define MyAppVersion "1.9.0"

[Setup]
AppId={{B3A1F0D2-5C7E-4E1B-9A55-6D0C3E7A1F42}
AppName=Mocha
AppVersion={#MyAppVersion}
AppPublisher=Shiv Jain
AppPublisherURL=https://github.com/shivjain123/My_lang_Mocha
DefaultDirName={localappdata}\Mocha
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
LicenseFile=..\LICENSE
OutputDir=Output
OutputBaseFilename=Mocha-Setup
Compression=lzma2
SolidCompression=yes
ChangesEnvironment=yes
CloseApplications=yes

[Files]
Source: "..\mocha.bat"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\mocha_*.py"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\nvcc_find.py"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\lib_defaults.json"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\lib_sigs.json"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\lib_params.json"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\native_aliases.json"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\native_rets.json"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\runtime_prelude.json"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\mocha_runtime.c"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\mocha_cuda_runtime.cu"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\mocha_cvode.c"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\mocha_cvode_sys.c"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\hello_cpp.cpp"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\zig_ffi.zig"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\lib\*"; DestDir: "{app}\lib"; Excludes: "*.o,*.obj,*.exe,*.ll,*.mode,*.flags"; Flags: ignoreversion recursesubdirs
Source: "..\lua-5.5.0_Win64_dllw6_lib\*"; DestDir: "{app}\lua-5.5.0_Win64_dllw6_lib"; Flags: ignoreversion recursesubdirs
Source: "..\wren\*"; DestDir: "{app}\wren"; Flags: ignoreversion recursesubdirs
Source: "..\sqlite-amalgamation-3510300\*"; DestDir: "{app}\sqlite-amalgamation-3510300"; Excludes: "*.o"; Flags: ignoreversion recursesubdirs
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\COMMERCIAL.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\THIRD_PARTY_LICENSES.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "pyembed\*"; DestDir: "{app}\python"; Flags: ignoreversion recursesubdirs

[Registry]
Root: HKCU; Subkey: "Environment"; ValueType: expandsz; ValueName: "Path"; \
  ValueData: "{olddata};{app}"; Check: NeedsAddPath('{app}')

[Run]
Filename: "{cmd}"; Parameters: "/C ""{app}\mocha.bat"" libs"; \
  StatusMsg: "Building the Mocha libraries (first run, this can take a few minutes)..."; \
  Flags: waituntilterminated; Check: ClangInstalled

[UninstallDelete]
Type: filesandordirs; Name: "{app}\build"
Type: filesandordirs; Name: "{app}\__pycache__"
Type: files; Name: "{app}\install_info.json"
Type: files; Name: "{app}\.mocha_update_check"
Type: filesandordirs; Name: "{app}\lib"
Type: files; Name: "{app}\*.o"
Type: files; Name: "{app}\*.o.flags"
Type: files; Name: "{app}\*.o.mode"
Type: files; Name: "{app}\sqlite-amalgamation-3510300\sqlite3.o"

[Code]
function NeedsAddPath(Param: string): Boolean;
var
  OrigPath: string;
begin
  Param := ExpandConstant(Param);
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', OrigPath) then
  begin
    Result := True;
    exit;
  end;
  Result := Pos(';' + Uppercase(Param) + ';', ';' + Uppercase(OrigPath) + ';') = 0;
end;

function ClangInstalled: Boolean;
var
  rc: Integer;
begin
  Result := FileExists(ExpandConstant('{commonpf64}\LLVM\bin\clang.exe'));
  if not Result then
    Result := Exec(ExpandConstant('{cmd}'), '/C where clang >nul 2>nul', '', SW_HIDE,
                   ewWaitUntilTerminated, rc) and (rc = 0);
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  rc: Integer;
begin
  if CurStep <> ssPostInstall then exit;
  SaveStringToFile(ExpandConstant('{app}\install_info.json'),
    '{"type": "installer", "version": "' + '{#MyAppVersion}' + '"}', False);
  if not ClangInstalled then
  begin
    if MsgBox('Mocha needs LLVM (Clang) to compile programs, and it was not found.' + #13#10 +
              'Install it now with winget?', mbConfirmation, MB_YESNO) = IDYES then
    begin
      if not Exec('winget', 'install -e --id LLVM.LLVM --accept-package-agreements --accept-source-agreements',
                  '', SW_SHOW, ewWaitUntilTerminated, rc) then
        MsgBox('winget was not found. Please install LLVM from https://llvm.org/releases/ and then run: mocha libs',
               mbInformation, MB_OK);
    end
    else
      MsgBox('Please install LLVM from https://llvm.org/releases/ and then run: mocha libs',
             mbInformation, MB_OK);
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  OrigPath, AppDir, Work: string;
  P: Integer;
begin
  if CurUninstallStep <> usPostUninstall then exit;
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', OrigPath) then exit;
  AppDir := ExpandConstant('{app}');
  Work := ';' + OrigPath + ';';
  P := Pos(';' + Uppercase(AppDir) + ';', Uppercase(Work));
  if P = 0 then exit;
  Delete(Work, P, Length(AppDir) + 1);
  Work := Copy(Work, 2, Length(Work) - 2);
  RegWriteExpandStringValue(HKCU, 'Environment', 'Path', Work);
end;