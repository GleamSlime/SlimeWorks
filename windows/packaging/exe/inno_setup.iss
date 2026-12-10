[Setup]
AppId={{APP_ID}}
AppVersion={{APP_VERSION}}
AppName=史莱姆工坊
AppPublisher=GleamSlime
AppPublisherURL=https://github.com/GleamSlime/slime_works
AppSupportURL=https://github.com/GleamSlime/slime_works
AppUpdatesURL=https://github.com/GleamSlime/slime_works/releases
DefaultDirName={autopf}\SlimeWorks
DefaultGroupName=史莱姆工坊
DisableProgramGroupPage=yes
OutputDir=.
OutputBaseFilename=史莱姆工坊_{{APP_VERSION}}_windows_x64
Compression=lzma2/ultra64
SolidCompression=yes
SetupIconFile={{SETUP_ICON_FILE}}
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
CloseApplications=force
UninstallDisplayIcon={app}\slime_works.exe

[Languages]
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: checkedonce
Name: "launchatstartup"; Description: "开机自动启动"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{{SOURCE_DIR}}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\史莱姆工坊"; Filename: "{app}\slime_works.exe"
Name: "{autodesktop}\史莱姆工坊"; Filename: "{app}\slime_works.exe"; Tasks: desktopicon
Name: "{userstartup}\史莱姆工坊"; Filename: "{app}\slime_works.exe"; Tasks: launchatstartup; WorkingDir: "{app}"

[Run]
Filename: "{app}\slime_works.exe"; Description: "{cm:LaunchProgram,史莱姆工坊}"; Flags: nowait postinstall skipifsilent

[Code]
{ 应用关闭窗口只是隐藏到托盘，进程会继续常驻并锁住 exe。Inno 的
  CloseApplications 依赖 Restart Manager，静默安装或用户选择「忽略」时会
  跳过被占用文件的替换却仍然返回成功，表现就是「装完重启还是旧版本」。
  这里在复制文件前强制结束主进程；结束后 Inno 才能可靠覆盖 exe/DLL。 }
procedure StopRunningApp;
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM slime_works.exe /T', '',
    SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
    StopRunningApp;
end;

{ 卸载同样先结束托盘进程，否则 exe 删不掉会留下旧文件，下次安装继续跑旧版。 }
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    StopRunningApp;
end;

