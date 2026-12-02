import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../utils/logger.dart';
import '../utils/system_proxy.dart';

/// Windows 全自动更新安装器（与 MacosUpdateInstaller 同构，语义对齐）。
///
/// 流程：下载 Inno Setup 安装器 exe → GitHub API digest 的 sha256 校验 →
/// 生成脱离会话的 PowerShell 脚本：等主进程退出 → 清掉仍占用安装目录的进程 →
/// 以静默参数把新版本**就地装进当前 exe 所在目录**（`/DIR`）→ 校验 exe 构建号
/// 确实前进后再重启，失败则拉起旧版本并保留安装日志。
///
/// 两个必须显式处理的坑（否则就是"进度 100% → 重启 → 还是老版本"）：
/// 1. 静默安装默认按 `DefaultDirName`（`%LOCALAPPDATA%\Programs\SlimeWorks`）落盘，
///    与"当前正在运行的那份安装"不一定是同一目录（历史版本/自定义目录/提权启动
///    都会让它变成 Program Files）。装到别处再重启 `Platform.resolvedExecutable`
///    当然跑的还是旧 exe，所以这里用 `/DIR=<当前目录>` 锁定就地更新。
/// 2. 静默模式下 Inno 关闭占用文件的行为不完全等同于交互模式，被其它实例或子
///    进程占用的 exe 会被跳过替换，但安装器仍然返回 0。这里显式传
///    `/CLOSEAPPLICATIONS /FORCECLOSEAPPLICATIONS`，并结束安装目录里的残留进程；
///    安装后再用文件版本的构建号做一次结果校验，没前进就按失败处理。
class WindowsUpdateInstaller {
  WindowsUpdateInstaller({required this.logger});

  final Loggers logger;

  static const _workDirName = 'SlimeWorksUpdate';

  Dio get _dio {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 30),
        followRedirects: true,
      ),
    );
    // GitHub 直链在部分网络环境不可达：自适应探测系统代理
    // （env 变量 → Windows 注册表 Internet Settings），无代理则直连
    final proxy = SystemProxy.applyToDio(dio);
    logger.info('[Windows 更新] 下载客户端就绪，代理: ${proxy ?? '直连'}');
    return dio;
  }

  /// 更新工作目录（%TEMP%\SlimeWorksUpdate）
  Directory get _workDir {
    final tmp =
        Platform.environment['TEMP'] ??
        Platform.environment['TMP'] ??
        Directory.systemTemp.path;
    return Directory('$tmp\\$_workDirName');
  }

  /// 下载安装器 exe；[expectedSha256] 非空时校验，不符即删除并抛错。
  Future<String> download({
    required String url,
    String? expectedSha256,
    void Function(int received, int total)? onProgress,
  }) async {
    final dir = _workDir;
    if (dir.existsSync()) {
      // 清掉上一轮的残留，避免新旧文件混在一起
      dir.deleteSync(recursive: true);
    }
    dir.createSync(recursive: true);
    final target = File('${dir.path}\\update_setup.exe');

    final resp = await _dio.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Accept': 'application/octet-stream'},
      ),
    );
    final totalHeader = resp.data?.contentLength;
    final raf = target.openSync(mode: FileMode.write);
    var received = 0;
    try {
      await for (final chunk in resp.data!.stream) {
        raf.writeFromSync(chunk);
        received += chunk.length;
        onProgress?.call(received, totalHeader ?? 0);
      }
    } finally {
      await raf.close();
    }

    // 完整性校验：sha256 来自 GitHub API 的 asset digest（HTTPS 信道内可信）
    if (expectedSha256 != null && expectedSha256.isNotEmpty) {
      final actual = (await target.openRead().transform(sha256).first)
          .toString();
      if (actual.toLowerCase() != expectedSha256.toLowerCase()) {
        target.deleteSync();
        throw StateError('安装包 sha256 校验不匹配（期望 $expectedSha256，实际 $actual）');
      }
      logger.info('[Windows 更新] sha256 校验通过: $actual');
    }
    return target.path;
  }

  /// 生成并脱离会话执行"等待→静默就地安装→校验→重启"脚本，随后主进程应尽快 exit(0)。
  Future<void> installAndRelaunch(
    String setupPath, {
    required String currentExe,
    required int mainPid,
  }) async {
    final scriptFile = File('${_workDir.path}\\sw_update_install.ps1');
    // Windows PowerShell 5.1 读取无 BOM 的 .ps1 时按系统 ANSI 解码：
    // 脚本里的中文会被当成乱码，极端情况下还会吞掉相邻的引号导致解析失败。
    // 统一写成带 UTF-8 BOM 的文件，脚本内容与日志就都不会被编码坑到。
    scriptFile.writeAsBytesSync(<int>[
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode(
        buildInstallerScript(
          setupPath: setupPath,
          currentExe: currentExe,
          mainPid: mainPid,
        ),
      ),
    ]);
    final proc = await Process.start('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      scriptFile.path,
    ], mode: ProcessStartMode.detached);
    logger.info('[Windows 更新] 安装接力脚本已脱离会话启动 (pid=${proc.pid})，主进程即将退出');
    // 给脚本足够时间拉起并进入等待循环，再主动退出：
    // Inno 无法替换正在运行的 exe，必须由脚本观察到主进程消失后才开装
    await Future<void>.delayed(const Duration(milliseconds: 500));
    exit(0);
  }

  /// 安装脚本正文（独立成 static 便于单测检查生成形态）。
  ///
  /// 注意 PowerShell here-string 里插值的都是我们自己拼好的字面量：
  /// 所有路径与 PID 走 _q() 的单引号转义，天然免疫注入。
  static String buildInstallerScript({
    required String setupPath,
    required String currentExe,
    required int mainPid,
  }) {
    String q(String s) => "'${s.replaceAll("'", "''")}'";
    final setup = q(setupPath);
    final exe = q(currentExe);

    return r'''
# SlimeWorks Windows 自动更新接力脚本（由 App 生成，勿手动编辑）
$ErrorActionPreference = 'Stop'
$Setup = __SETUP__
$Exe = __EXE__
$Pid_ = __PID__
$WorkDir = Split-Path -Parent $Setup
$InstallDir = Split-Path -Parent $Exe
$Log = Join-Path $WorkDir 'install.log'
$SetupLog = Join-Path $WorkDir 'setup.log'
function Log($m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Out-File -FilePath $Log -Append -Encoding utf8 }

# 读取 exe 文件版本的构建号（CI 写入的第 4 段，形如 1.0.0.254）；读不到返回 -1
function Get-ExeBuild([string]$Path) {
  try {
    if (-not (Test-Path -LiteralPath $Path)) { return -1 }
    $ver = (Get-Item -LiteralPath $Path).VersionInfo.FileVersion
    if ([string]::IsNullOrWhiteSpace($ver)) { return -1 }
    $parts = $ver.Split('.')
    $n = 0
    if ([int]::TryParse($parts[$parts.Length - 1], [ref]$n)) { return $n }
    return -1
  } catch { return -1 }
}

# 结束仍从安装目录启动的其它进程：它们锁住 exe/DLL 时，Inno 会跳过文件替换
# 却仍然返回 0，表现出来的就是"装完重启还是旧版本"
function Stop-InstallDirProcesses([string]$Dir) {
  $prefix = $Dir + '\'
  Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
    $procPath = $null
    try { $procPath = $_.Path } catch { }
    if ($procPath -and $procPath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
      Log "结束占用进程 $($_.Id)：$procPath"
      Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
    }
  }
}

$OldBuild = Get-ExeBuild $Exe
Log "当前构建号：$OldBuild，安装目录：$InstallDir"

Log "等待主进程 $Pid_ 退出…"
$deadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $deadline) {
  if (-not (Get-Process -Id $Pid_ -ErrorAction SilentlyContinue)) { break }
  Start-Sleep -Milliseconds 500
}
if (Get-Process -Id $Pid_ -ErrorAction SilentlyContinue) {
  Log "主进程超时未退出，Stop-Process 强制结束"
  Stop-Process -Id $Pid_ -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
}

Stop-InstallDirProcesses $InstallDir
Start-Sleep -Milliseconds 500

Log "开始静默安装：$Setup"
# /DIR 把安装目标锁定为当前正在运行的那份安装，避免默认目录与实际安装目录不一致
# /CLOSEAPPLICATIONS、/FORCECLOSEAPPLICATIONS：静默模式下显式开启关停占用文件的进程
# /NORESTARTAPPLICATIONS：只由本脚本负责重启，避免 Inno 再拉起一份重复实例
$arguments = @(
  '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-',
  '/CLOSEAPPLICATIONS', '/FORCECLOSEAPPLICATIONS', '/NORESTARTAPPLICATIONS',
  "/LOG=`"$SetupLog`"", "/DIR=`"$InstallDir`""
)
$p = $null
try {
  $p = Start-Process -FilePath $Setup -ArgumentList $arguments -Wait -PassThru
} catch {
  # 安装器根本起不来（被杀软拦截等）也要把旧版本拉回来，不能留下空窗
  Log "启动安装器失败：$_"
  try { Start-Process -FilePath $Exe -WorkingDirectory $InstallDir } catch { Log "重启失败：$_" }
  exit 1
}
Log "安装器退出码 $($p.ExitCode)"
if ($p.ExitCode -ne 0) {
  Log "安装失败，保持原版本；安装日志：$SetupLog"
  try { Start-Process -FilePath $Exe -WorkingDirectory $InstallDir } catch { Log "重启失败：$_" }
  exit 1
}

$NewBuild = Get-ExeBuild $Exe
Log "安装后构建号：$NewBuild"
if ($OldBuild -ge 0 -and $NewBuild -ge 0 -and $NewBuild -le $OldBuild) {
  Log "安装未生效（exe 构建号未前进），重启原版本；安装日志：$SetupLog"
  try { Start-Process -FilePath $Exe -WorkingDirectory $InstallDir } catch { Log "重启失败：$_" }
  exit 1
}

Log "安装成功，重启应用"
try { Start-Process -FilePath $Exe -WorkingDirectory $InstallDir } catch { Log "重启失败：$_" }

# 收尾：删掉工作目录里除日志外的一切
Remove-Item -LiteralPath $Setup -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "$PSCommandPath" -Force -ErrorAction SilentlyContinue
'''
        .replaceAll('__SETUP__', setup)
        .replaceAll('__EXE__', exe)
        .replaceAll('__PID__', '$mainPid');
  }
}
