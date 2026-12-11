import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'system_tray_service.dart';
import '../utils/logger.dart';
import '../utils/system_proxy.dart';
import 'app_info_service.dart';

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

  /// 启动"等待→静默就地安装→校验→重启"接力器，收到它的启动回执后退出主进程。
  ///
  /// 优先使用随安装包分发的原生 [_relayExeName]；PowerShell 只作为开发版兜底。
  /// 旧实现直接使用 ProcessStartMode.detached，且不检查子进程是否真的执行：
  /// 在部分无控制台/安全软件环境里 PowerShell 会静默退出，主程序却照常 exit，
  /// 最终表现就是“下载完→应用关闭→没有安装→手动打开仍是旧版本”。
  Future<void> installAndRelaunch(
    String setupPath, {
    required String currentExe,
    required int mainPid,
    int? expectedBuildCode,
    String? expectedBuildNumber,
    String? expectedSha256,
  }) async {
    final workDir = _workDir;
    final startedFile = File('${workDir.path}\\relay-started.json');
    final sessionFile = File('${workDir.path}\\relay-session.json');
    final resultFile = File('${workDir.path}\\result.json');
    for (final file in [startedFile, sessionFile, resultFile]) {
      if (file.existsSync()) file.deleteSync();
    }

    final expectedNumber = expectedBuildNumber ?? AppInfoService.buildNumber;
    final relayPath = await _prepareRelay(currentExe, workDir);
    final Process proc;
    final List<String> arguments;
    if (relayPath != null) {
      arguments = <String>[
        '--setup',
        setupPath,
        '--exe',
        currentExe,
        '--work-dir',
        workDir.path,
        '--pid',
        '$mainPid',
        '--expected-code',
        '${expectedBuildCode ?? 0}',
        '--expected-number',
        expectedNumber,
        if (expectedSha256 != null && expectedSha256.isNotEmpty) ...[
          '--sha256',
          expectedSha256,
        ],
      ];
      proc = await Process.start(
        relayPath,
        arguments,
        mode: ProcessStartMode.normal,
      );
    } else {
      final scriptFile = File('${workDir.path}\\sw_update_install.ps1');
      // Windows PowerShell 5.1 读取无 BOM 的 .ps1 时按系统 ANSI 解码，中文
      // 乱码可能破坏引号；统一写 UTF-8 BOM。
      scriptFile.writeAsBytesSync(<int>[
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode(
          buildInstallerScript(
            setupPath: setupPath,
            currentExe: currentExe,
            mainPid: mainPid,
            expectedBuildCode: expectedBuildCode,
            expectedBuildNumber: expectedNumber,
            expectedSha256: expectedSha256,
          ),
        ),
      ]);
      arguments = <String>[
        '-NoLogo',
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        scriptFile.path,
      ];
      proc = await Process.start(
        'powershell.exe',
        arguments,
        mode: ProcessStartMode.normal,
      );
    }

    // 必须消费 stdout/stderr，否则子进程写满管道后会永久阻塞。
    final stdoutFile = File('${workDir.path}\\relay-stdout.log');
    final stderrFile = File('${workDir.path}\\relay-stderr.log');
    final stdoutSink = stdoutFile.openWrite(mode: FileMode.append);
    final stderrSink = stderrFile.openWrite(mode: FileMode.append);
    proc.stdout.listen(stdoutSink.add, onError: (_) {});
    proc.stderr.listen(stderrSink.add, onError: (_) {});

    // 接力器会在任何安装/提权动作前写回执。没有回执就绝不能关闭主程序。
    var ready = false;
    Object? earlyExitCode;
    proc.exitCode.then((code) {
      if (!ready) earlyExitCode = code;
    });
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(deadline)) {
      if (startedFile.existsSync() && startedFile.lengthSync() > 0) {
        ready = true;
        break;
      }
      if (earlyExitCode != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!ready) {
      final detail = stderrFile.existsSync()
          ? stderrFile.readAsStringSync().trim()
          : '';
      logger.error(
        '[Windows 更新] 接力进程未就绪 pid=${proc.pid} '
        'exit=$earlyExitCode stderr=$detail',
      );
      // 超时不代表子进程永远不会醒；保留它可能在用户继续使用时突然杀进程。
      if (earlyExitCode == null) proc.kill();
      await stdoutSink.flush();
      await stderrSink.flush();
      await stdoutSink.close();
      await stderrSink.close();
      throw StateError(
        '更新接力程序未能启动${earlyExitCode == null ? '（15 秒内无响应）' : '（退出码 $earlyExitCode）'}'
        '${detail.isEmpty ? '' : '：$detail'}',
      );
    }

    logger.info(
      '[Windows 更新] 安装接力器已就绪 (pid=${proc.pid}, '
      '${relayPath == null ? 'PowerShell' : '原生'})，主进程即将退出',
    );
    Loggers.flushLogsNow();
    // exit() 不执行 GetX 生命周期，先同步移除托盘图标，避免留下失效图标。
    await SystemTrayService.prepareForExitIfRegistered();
    Loggers.flushLogsNow();
    // 给接力器时间进入等待主进程退出的循环；它本身也会按 PID 等待并兜底强杀。
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }

  /// 把原生接力器复制到临时目录。它不能从安装目录直接运行：安装器会替换
  /// 整个目录，运行中的 exe 会造成新的文件占用。
  Future<String?> _prepareRelay(String currentExe, Directory workDir) async {
    final source = File('${File(currentExe).parent.path}\\$_relayExeName');
    if (!source.existsSync()) {
      logger.info('[Windows 更新] 未找到原生接力器，使用 PowerShell 兜底: ${source.path}');
      return null;
    }
    final target = File('${workDir.path}\\$_relayExeName');
    try {
      source.copySync(target.path);
      return target.path;
    } catch (e) {
      logger.error('[Windows 更新] 复制原生接力器失败，改用 PowerShell: $e');
      return null;
    }
  }

  static const _relayExeName = 'slime_update_relay.exe';

  /// 下次启动时回读上次更新接力结果。结果文件只由接力器在安装结束时写入，
  /// 因此不会把“本次刚开始”的运行状态误报成失败。
  static Future<void> reportPreviousAttempt(Loggers log) async {
    if (!Platform.isWindows) return;
    try {
      final dir = Directory(
        '${Platform.environment['TEMP'] ?? Directory.systemTemp.path}'
        '\\$_workDirName',
      );
      final resultFile = File('${dir.path}\\result.json');
      final startedFile = File('${dir.path}\\relay-started.json');
      if (!resultFile.existsSync()) {
        if (startedFile.existsSync()) {
          final startedAt = startedFile.lastModifiedSync();
          final sessionFile = File('${dir.path}\\relay-session.json');
          final session = sessionFile.existsSync()
              ? sessionFile.readAsStringSync()
              : '{}';
          // 主进程刚退出、安装仍在进行时不要误报；超过 10 分钟仍无结果才记录。
          if (DateTime.now().difference(startedAt) >
              const Duration(minutes: 10)) {
            log.error('[Windows 更新] 上次接力没有结果，最后状态: $session');
          }
        }
        return;
      }
      final raw = resultFile.readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final success = decoded['success'] == true;
      final reason = '${decoded['reason'] ?? ''}';
      final stage = '${decoded['stage'] ?? ''}';
      final expected = decoded['expectedBuild'];
      final installed = decoded['installedBuild'];
      if (success) {
        log.info(
          '[Windows 更新] 上次自动安装成功（target=$expected, '
          'installed=$installed, stage=$stage）',
        );
      } else {
        log.error(
          '[Windows 更新] 上次自动安装失败（stage=$stage, target=$expected, '
          'installed=$installed）：$reason；日志=${dir.path}',
        );
      }
      final restartFile = File('${dir.path}\\restart.json');
      if (restartFile.existsSync()) {
        log.info('[Windows 更新] 上次重启回执: ${restartFile.readAsStringSync()}');
      }
      // 只报告一次，避免每次启动重复刷同一条错误。started 标记也必须清掉，
      // 否则十分钟后会被当成“上次接力没有结果”再报一次。
      resultFile.deleteSync();
      if (startedFile.existsSync()) startedFile.deleteSync();
    } catch (e) {
      log.error('[Windows 更新] 读取上次安装结果失败: $e');
    }
  }

  /// 安装脚本正文（独立成 static 便于单测检查生成形态）。
  ///
  /// 注意 PowerShell here-string 里插值的都是我们自己拼好的字面量：
  /// 所有路径与 PID 走 _q() 的单引号转义，天然免疫注入。
  static String buildInstallerScript({
    required String setupPath,
    required String currentExe,
    required int mainPid,
    int? expectedBuildCode,
    String? expectedBuildNumber,
    String? expectedSha256,
  }) {
    String q(String s) => "'${s.replaceAll("'", "''")}'";
    final setup = q(setupPath);
    final exe = q(currentExe);
    final expectedCode = expectedBuildCode ?? 0;
    final expectedNumber = q(expectedBuildNumber ?? '');
    final sha256 = q(expectedSha256 ?? '');

    return r'''
# SlimeWorks Windows 自动更新接力脚本（由 App 生成，勿手动编辑）
$ErrorActionPreference = 'Stop'
$Setup = __SETUP__
$Exe = __EXE__
$Pid_ = __PID__
$ExpectedBuild = __EXPECTED_CODE__
$ExpectedBuildNumber = __EXPECTED_NUMBER__
$ExpectedSha256 = __EXPECTED_SHA256__
$WorkDir = Split-Path -Parent $Setup
$InstallDir = Split-Path -Parent $Exe
$Log = Join-Path $WorkDir 'install.log'
$SetupLog = Join-Path $WorkDir 'setup.log'
$ResultFile = Join-Path $WorkDir 'result.json'
function Log($m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Out-File -FilePath $Log -Append -Encoding utf8 }
$script:Stage = 'starting'
function Write-Session([string]$Stage, [string]$Error = '') {
  try {
    $script:Stage = $Stage
    [ordered]@{
      stage = $Stage
      error = $Error
      relayPid = $PID
      updatedAt = (Get-Date).ToString('s')
    } | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $WorkDir 'relay-session.json') -Encoding utf8
  } catch { }
}

# App 只有看到这个回执才会退出主进程；脚本在解析阶段就失败时不会产生回执，
# Dart 会保留 App 并提示“接力程序未能启动”，不再静默关闭。
try {
  [ordered]@{
    relayPid = $PID
    startedAt = (Get-Date).ToString('s')
    setupPath = $Setup
    exe = $Exe
  } | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $WorkDir 'relay-started.json') -Encoding utf8
  Write-Session 'powershell-running'
} catch { }

# Flutter 3.50 的 FileVersion/ProductVersion 均为 1.0.0+277，不是 1.0.0.277。
# 兼容旧包的四段数字形式，避免校验恒返回 -1。
function Get-ExeBuild([string]$Path) {
  try {
    if (-not (Test-Path -LiteralPath $Path)) { return -1 }
    $info = (Get-Item -LiteralPath $Path).VersionInfo
    foreach ($ver in @($info.ProductVersion, $info.FileVersion)) {
      if ([string]::IsNullOrWhiteSpace($ver)) { continue }
      $match = [regex]::Match($ver, '\+(\d+)(?:[._-]|$)')
      if (-not $match.Success) { $match = [regex]::Match($ver, '\.(\d+)$') }
      if ($match.Success) { return [int]$match.Groups[1].Value }
    }
    return -1
  } catch { return -1 }
}

# exe 的版本资源可能已更新，但 data\app.so 被占用/跳过时，关于页仍是旧构建。
# 直接核对 CI 注入到 Dart 快照里的日期.commit 字符串。
function Test-AppSnapshot {
  if ([string]::IsNullOrWhiteSpace($ExpectedBuildNumber)) { return $true }
  $snapshot = Join-Path $InstallDir 'data\app.so'
  if (-not (Test-Path -LiteralPath $snapshot)) {
    Log "缺少 Flutter 产物：$snapshot"
    return $false
  }
  # 只校验 CI 的 日期.commit 形式；自定义 tag 没有对应注入值时不做该项判断。
  if ($ExpectedBuildNumber -notmatch '^\d{8}\.[0-9a-fA-F]+$') { return $true }
  $needle = [System.Text.Encoding]::ASCII.GetBytes($ExpectedBuildNumber)
  $buffer = New-Object byte[] 1048576
  try {
    $stream = [System.IO.File]::OpenRead($snapshot)
    try {
      $carry = New-Object byte[] ($needle.Length - 1)
      $carryLen = 0
      while ($true) {
        $read = $stream.Read($buffer, 0, $buffer.Length)
        if ($read -le 0) { break }
        $combined = New-Object byte[] ($carryLen + $read)
        [Array]::Copy($carry, 0, $combined, 0, $carryLen)
        [Array]::Copy($buffer, 0, $combined, $carryLen, $read)
        $text = [System.Text.Encoding]::ASCII.GetString($combined)
        if ($text.Contains($ExpectedBuildNumber)) { return $true }
        $carryLen = [Math]::Min($needle.Length - 1, $combined.Length)
        [Array]::Copy($combined, $combined.Length - $carryLen, $carry, 0, $carryLen)
      }
      return $false
    } finally { $stream.Dispose() }
  } catch {
    Log "读取 Flutter 产物失败：$_"
    return $false
  }
}

function Write-Result([bool]$Success, [string]$Reason) {
  try {
    $result = [ordered]@{
      success = $Success
      reason = $Reason
      expectedBuild = $ExpectedBuild
      installedBuild = Get-ExeBuild $Exe
      log = $Log
      setupLog = $SetupLog
      time = (Get-Date).ToString('s')
    }
    $result['stage'] = $script:Stage
    $json = $result | ConvertTo-Json -Compress
    [System.IO.File]::WriteAllText($ResultFile, $json, (New-Object System.Text.UTF8Encoding($false)))
  } catch { Log "写入结果文件失败：$_" }
}

function Restart-App {
  # 单实例互斥由新版本提供；重启前确保没有刚被脚本拉起或残留的实例。
  Stop-AppProcesses
  Wait-AppProcessesStopped
  try { Start-Process -FilePath $Exe -WorkingDirectory $InstallDir } catch { Log "重启失败：$_" }
}

function Show-Failure([string]$Reason) {
  try {
    Add-Type -AssemblyName System.Windows.Forms | Out-Null
    [System.Windows.Forms.MessageBox]::Show(
      "自动更新未完成：$Reason`r`n`r`n安装日志：$SetupLog`r`n结果文件：$ResultFile",
      '史莱姆工坊更新失败', 'OK', 'Warning') | Out-Null
  } catch { Log "显示失败提示异常：$_" }
}

function Fail-Update([string]$Reason) {
  Log "更新失败：$Reason；安装日志：$SetupLog"
  Write-Session 'failed' $Reason
  Write-Result $false $Reason
  Restart-App
  Show-Failure $Reason
  exit 1
}

# 返回空串表示成功，否则返回未生效原因。
function Complete-Install {
  $NewBuild = Get-ExeBuild $Exe
  $snapshotOk = Test-AppSnapshot
  Log "安装后构建号：$NewBuild，Flutter 产物校验：$snapshotOk"
  $versionMismatch = $false
  if ($ExpectedBuild -gt 0) {
    $versionMismatch = ($NewBuild -lt $ExpectedBuild)
  } elseif ($OldBuild -ge 0 -and $NewBuild -le $OldBuild) {
    $versionMismatch = $true
  }
  if ($versionMismatch) {
    return "安装未生效：exe 构建号 $NewBuild，目标 $ExpectedBuild"
  }
  if (-not $snapshotOk) { return '安装未生效：Flutter 产物仍是旧版本' }

  Write-Session 'install-verified'
  Write-Result $true ''
  Log "安装成功，重启应用"
  Restart-App
  $restart = [ordered]@{
    startedAt = (Get-Date).ToString('s')
    exe = $Exe
  } | ConvertTo-Json -Compress
  [System.IO.File]::WriteAllText((Join-Path $WorkDir 'restart.json'), $restart, (New-Object System.Text.UTF8Encoding($false)))
  Remove-Item -LiteralPath $Setup -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath "$PSCommandPath" -Force -ErrorAction SilentlyContinue
  exit 0
}

# 结束所有同名界面实例，并顺带清理安装目录里的节点等子进程。
# 只按当前目录匹配会漏掉历史安装目录：旧进程继续运行时，重启当前路径
# 看起来就像“更新后还是老版本”，托盘里也会留下多个图标。
function Stop-AppProcesses([string]$Dir = '') {
  $targets = @{}
  Get-Process -Name 'slime_works' -ErrorAction SilentlyContinue | ForEach-Object {
    $targets[$_.Id] = $_
  }
  if (-not [string]::IsNullOrWhiteSpace($Dir)) {
    $fullDir = [System.IO.Path]::GetFullPath($Dir).TrimEnd('\')
    $root = [System.IO.Path]::GetPathRoot($fullDir)
    # 盘符根目录不能做前缀匹配，否则会误杀同盘所有进程；同名实例仍会清理。
    if ($fullDir.Length -gt $root.TrimEnd('\').Length) {
      $prefix = $fullDir + '\'
      Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        $procPath = $null
        try { $procPath = $_.Path } catch { }
        if ($procPath -and $procPath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
          $targets[$_.Id] = $_
        }
      }
    }
  }
  foreach ($proc in $targets.Values) {
    if ($proc.Id -eq $PID) { continue }
    $procPath = $null
    try { $procPath = $proc.Path } catch { }
    Log "结束残留界面进程 $($proc.Id)：$procPath"
    & "$env:SystemRoot\System32\taskkill.exe" /PID $proc.Id /T /F 2>$null | Out-Null
    Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
  }
}

function Wait-AppProcessesStopped {
  # 强杀是异步的；互斥量要等进程对象完全退出后才释放，不能只固定睡眠。
  for ($i = 0; $i -lt 50; $i++) {
    $remaining = @(Get-Process -Name 'slime_works' -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) { return $true }
    Start-Sleep -Milliseconds 200
  }
  Log "等待界面进程退出超时：$(@(Get-Process -Name 'slime_works' -ErrorAction SilentlyContinue | ForEach-Object { $_.Id }) -join ',')"
  return $false
}

function Stop-InstallDirProcesses([string]$Dir) {
  Stop-AppProcesses $Dir
}

# 只读属性会让 Inno 在静默模式下默认 Abort，表现为安装失败或跳过文件。
# 只处理主目录文件和 Flutter 产物，不递归跟随目录联接。
function Clear-ReadOnlyAttributes([string]$Dir) {
  try {
    $files = @(Get-ChildItem -LiteralPath $Dir -Force -File -ErrorAction SilentlyContinue)
    $snapshot = Join-Path $Dir 'data\app.so'
    if (Test-Path -LiteralPath $snapshot) { $files += Get-Item -LiteralPath $snapshot -Force }
    foreach ($file in $files) {
      if ($file.IsReadOnly) {
        Log "清除只读属性：$($file.FullName)"
        $file.IsReadOnly = $false
      }
    }
  } catch { Log "清理只读属性异常：$_" }
}

# 能创建临时文件不代表正在运行的 exe 可替换；单独以独占读写方式探测。
function Test-ExeReplaceable {
  $stream = $null
  try {
    $stream = [System.IO.File]::Open($Exe, 'Open', 'ReadWrite', 'None')
    return $true
  } catch {
    Log "主程序仍被占用或不可写：$_"
    return $false
  } finally {
    if ($stream -ne $null) { $stream.Dispose() }
  }
}

function Verify-SetupHash {
  if ([string]::IsNullOrWhiteSpace($ExpectedSha256)) {
    Log '缺少安装包摘要，跳过提权前二次校验'
    return $false
  }
  try {
    $actual = (Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $ExpectedSha256.ToLowerInvariant()) {
      Log "提权前摘要不一致：期望 $ExpectedSha256，实际 $actual"
      return $false
    }
    return $true
  } catch {
    Log "提权前摘要校验异常：$_"
    return $false
  }
}

function Test-InstallDirWritable([string]$Dir) {
  $probe = Join-Path $Dir ".sw_update_$PID.tmp"
  try {
    [System.IO.File]::WriteAllText($probe, '')
    Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
    return $true
  } catch {
    Log "安装目录不可写：$Dir；$_"
    return $false
  }
}

$OldBuild = Get-ExeBuild $Exe
Log "当前构建号：$OldBuild，目标构建号：$ExpectedBuild，安装目录：$InstallDir"
if (Test-Path -LiteralPath $ResultFile) {
  Remove-Item -LiteralPath $ResultFile -Force -ErrorAction SilentlyContinue
}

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
Start-Sleep -Seconds 1
Stop-InstallDirProcesses $InstallDir
Clear-ReadOnlyAttributes $InstallDir

$usedElevation = $false
$dirWritable = Test-InstallDirWritable $InstallDir
$exeReplaceable = $false
for ($i = 0; $i -lt 10; $i++) {
  $exeReplaceable = Test-ExeReplaceable
  if ($exeReplaceable) { break }
  Start-Sleep -Milliseconds 1000
}
if (-not $dirWritable -or -not $exeReplaceable) {
  if (Verify-SetupHash) {
    $usedElevation = $true
    Log "当前权限不足，请求管理员权限运行已校验的安装器"
    $SetupLog = Join-Path $WorkDir 'setup-elevated.log'
    $elevatedArgs = @(
      '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-',
      '/CLOSEAPPLICATIONS', '/FORCECLOSEAPPLICATIONS', '/NORESTARTAPPLICATIONS',
      "/LOG=`"$SetupLog`"", "/DIR=`"$InstallDir`""
    )
    try {
      $elevated = Start-Process -FilePath $Setup -ArgumentList $elevatedArgs `
        -Verb RunAs -Wait -PassThru
      Log "提权安装器退出码 $($elevated.ExitCode)"
      if ($elevated.ExitCode -ne 0) {
        Fail-Update "管理员安装返回码 $($elevated.ExitCode)，安装失败"
      }
      $elevatedReason = Complete-Install
      Fail-Update $elevatedReason
    } catch {
      Fail-Update "安装目录需要管理员权限，或 UAC 被取消（$_）"
    }
  } else {
    Fail-Update '安装目录不可写，且没有可信安装包摘要用于管理员安装'
  }
}

$lastReason = '未知错误'
for ($attempt = 1; (-not $usedElevation) -and $attempt -le 2; $attempt++) {
  $SetupLog = Join-Path $WorkDir "setup-$attempt.log"
  if (-not (Test-ExeReplaceable)) {
    $lastReason = '主程序仍被占用或不可写，请关闭其它实例后重试'
    Log $lastReason
    Start-Sleep -Seconds 2
    Stop-InstallDirProcesses $InstallDir
    continue
  }
  Log "开始第 $attempt 次静默安装：$Setup"
  # /DIR 锁定当前运行目录；Inno 命令行优先级高于注册表中的上次安装目录。
  # /CLOSEAPPLICATIONS /FORCECLOSEAPPLICATIONS 显式处理托盘及其它残留实例。
  $arguments = @(
    '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-',
    '/CLOSEAPPLICATIONS', '/FORCECLOSEAPPLICATIONS', '/NORESTARTAPPLICATIONS',
    "/LOG=`"$SetupLog`"", "/DIR=`"$InstallDir`""
  )
  try {
    $p = Start-Process -FilePath $Setup -ArgumentList $arguments -Wait -PassThru
  } catch {
    $lastReason = "启动安装器失败：$_"
    Log $lastReason
    continue
  }
  Log "安装器退出码 $($p.ExitCode)"
  if ($p.ExitCode -ne 0) {
    $lastReason = "安装器返回码 $($p.ExitCode)，安装失败，保持原版本"
    Log $lastReason
    continue
  }

  $reason = Complete-Install
  if ([string]::IsNullOrWhiteSpace($reason)) { $reason = '安装结果校验失败' }
  $lastReason = $reason
  Log $lastReason
  Stop-InstallDirProcesses $InstallDir
  Start-Sleep -Seconds 1
}

Fail-Update $lastReason
'''
        .replaceAll('__SETUP__', setup)
        .replaceAll('__EXE__', exe)
        .replaceAll('__PID__', '$mainPid')
        .replaceAll('__EXPECTED_CODE__', '$expectedCode')
        .replaceAll('__EXPECTED_NUMBER__', expectedNumber)
        .replaceAll('__EXPECTED_SHA256__', sha256);
  }
}
