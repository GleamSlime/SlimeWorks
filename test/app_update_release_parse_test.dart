import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/app_update_service.dart';
import 'package:slime_works/core/services/macos_update_installer.dart';
import 'package:slime_works/core/services/system_tray_service.dart';
import 'package:slime_works/core/services/windows_update_installer.dart';

/// 应用更新链路的两块纯逻辑：GitHub Release JSON 解析与 macOS 替换脚本生成。
/// （网络获取与真实安装在 flutter test 环境不可达，见文件头说明。）
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppUpdateService.parseRelease', () {
    test('标准 Release：解出版本/构建号/提交正文/DMG 地址与 sha256', () {
      final info = AppUpdateService.parseRelease(<String, dynamic>{
        'tag_name': 'v1.0.0+20261107.ae4a4a2',
        'name': 'SlimeWorks v1.0.0',
        'body': '### 提交记录\n- `ae4a4a2` ci: 代码生成',
        'html_url':
            'https://github.com/GleamSlime/SlimeWorks/releases/tag/v1.0.0%2B20261107.ae4a4a2',
        'assets': <dynamic>[
          <String, dynamic>{
            'name': 'app-release.apk',
            'browser_download_url': 'https://github.com/x/app-release.apk',
            'digest': 'sha256:15064931',
          },
          <String, dynamic>{
            'name': 'slime_works-1.0.0+155-macos.dmg',
            'browser_download_url':
                'https://github.com/x/slime_works-1.0.0%2B155-macos.dmg',
            'digest': 'sha256:64e6fe0d',
          },
          <String, dynamic>{
            'name': '_1.0.0+155_windows_x64.exe',
            'browser_download_url':
                'https://github.com/x/_1.0.0%2B155_windows_x64.exe',
            'digest': 'sha256:607f8b04',
          },
        ],
      });
      expect(info, isNotNull);
      expect(info!.version, '1.0.0');
      expect(info.buildNumber, '20261107.ae4a4a2');
      expect(info.description, contains('提交记录'));
      // 比较用数字构建号取自 DMG 资产名的 +N（CI run_number）
      expect(info.remoteBuildCode, 155);
      expect(info.downloadUrl, contains('macos.dmg'));
      expect(info.sha256, '64e6fe0d');
      expect(info.releaseUrl, contains('releases/tag'));
      // Windows Inno 安装包直链同样解析出来（自动安装用）
      expect(info.windowsDownloadUrl, contains('windows_x64.exe'));
      expect(info.windowsSha256, '607f8b04');
      // 平台资产存在性：该 Release 带 dmg + windows exe + apk，不带 ipa
      expect(info.hasDmg, isTrue);
      expect(info.hasWindowsInstaller, isTrue);
      expect(info.hasIpa, isFalse);
      expect(info.hasApk, isTrue);
    });

    test('同时带 ipa/apk 时标记 iOS/Android 包可用', () {
      final info = AppUpdateService.parseRelease(<String, dynamic>{
        'tag_name': 'v1.0.0+20261107.ae4a4a2',
        'html_url': 'https://github.com/x/releases/tag/v1.0.0',
        'assets': <dynamic>[
          <String, dynamic>{
            'name': 'slime_works-1.0.0+155-macos.dmg',
            'browser_download_url': 'https://github.com/x/macos.dmg',
          },
          <String, dynamic>{
            'name': 'default.ipa',
            'browser_download_url': 'https://github.com/x/default.ipa',
          },
          <String, dynamic>{
            'name': 'app-release.apk',
            'browser_download_url': 'https://github.com/x/app-release.apk',
          },
        ],
      });
      expect(info!.hasIpa, isTrue);
      expect(info.hasApk, isTrue);
      expect(
        AppUpdateService.hasPackageForUpdate(info, UpdatePlatform.ios),
        isTrue,
      );
      expect(
        AppUpdateService.hasPackageForUpdate(info, UpdatePlatform.android),
        isTrue,
      );
    });

    test('缺当前平台安装包时不算可更新（幽灵更新）', () {
      // 模拟一次「只发布了 tag、iOS 打包失败」的 Release：有 DMG 无 ipa
      final onlyMac = AppUpdateService.parseRelease(<String, dynamic>{
        'tag_name': 'v1.0.0+20261107.ae4a4a2',
        'html_url': 'https://github.com/x/releases/tag/v1.0.0',
        'assets': <dynamic>[
          <String, dynamic>{
            'name': 'slime_works-1.0.0+155-macos.dmg',
            'browser_download_url': 'https://github.com/x/macos.dmg',
          },
        ],
      })!;
      expect(onlyMac.hasIpa, isFalse);
      expect(
        AppUpdateService.hasPackageForUpdate(onlyMac, UpdatePlatform.ios),
        isFalse,
      );
      expect(
        AppUpdateService.hasPackageForUpdate(onlyMac, UpdatePlatform.windows),
        isFalse,
      );
      expect(
        AppUpdateService.hasPackageForUpdate(onlyMac, UpdatePlatform.android),
        isFalse,
      );
      expect(
        AppUpdateService.hasPackageForUpdate(onlyMac, UpdatePlatform.macos),
        isTrue,
      );
    });

    test('无 digest / 无 DMG：sha256 为空，downloadUrl 回退 Release 页面', () {
      final info = AppUpdateService.parseRelease(<String, dynamic>{
        'tag_name': 'v1.2.3+20260101.abc1234',
        'html_url': 'https://github.com/x/releases/tag/v1.2.3',
        'assets': <dynamic>[],
      });
      expect(info!.version, '1.2.3');
      expect(info.remoteBuildCode, isNull);
      expect(info.sha256, isNull);
      expect(info.windowsDownloadUrl, isNull);
      expect(info.downloadUrl, info.releaseUrl);
    });

    test('只有 Windows 安装包时也能解析数字构建号', () {
      final info = AppUpdateService.parseRelease(<String, dynamic>{
        'tag_name': 'v1.0.0+20261204.666f16d',
        'html_url': 'https://github.com/x/releases/tag/v1.0.0',
        'assets': <dynamic>[
          <String, dynamic>{
            'name': '_1.0.0+277_windows_x64.exe',
            'browser_download_url': 'https://github.com/x/windows.exe',
          },
        ],
      })!;
      expect(info.hasWindowsInstaller, isTrue);
      expect(info.remoteBuildCode, 277);
    });

    test('数字构建号相等或回退时不允许覆盖安装', () {
      expect(
        AppUpdateService.isRemoteBuildNewer(
          remoteBuildCode: 277,
          currentBuildCode: 277,
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isRemoteBuildNewer(
          remoteBuildCode: 276,
          currentBuildCode: 277,
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isRemoteBuildNewer(
          remoteBuildCode: 278,
          currentBuildCode: 277,
        ),
        isTrue,
      );
    });

    test('区分独立 OTA 宿主与主 Release iOS 构建信息', () {
      expect(
        AppUpdateService.isIndependentOtaHost(
          buildNumber: '31',
          buildCode: '31',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isIndependentOtaHost(
          buildNumber: '20261205.ae4a4a2',
          buildCode: '31',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isIndependentOtaHost(buildNumber: '', buildCode: ''),
        isFalse,
      );
    });

    test('OTA 宿主不受桌面 DMG 构建号影响，只按营销版本判断整包', () {
      expect(
        AppUpdateService.isIosFullUpdateAvailable(
          remoteVersion: '1.0.0',
          localVersion: '1.0.0',
        ),
        isFalse,
        reason: '桌面 run_number 更大也不能触发 iOS 整包拦截',
      );
      expect(
        AppUpdateService.isIosFullUpdateAvailable(
          remoteVersion: '1.1.0',
          localVersion: '1.0.0',
        ),
        isTrue,
      );
    });

    test('缺 tag：解析失败返回 null', () {
      expect(AppUpdateService.parseRelease(<String, dynamic>{}), isNull);
    });
  });

  group('MacosUpdateInstaller.buildInstallerScript', () {
    test('脚本包含完整替换流程骨架与注入值', () {
      final script = MacosUpdateInstaller.buildInstallerScript(
        dmgPath: '/tmp/SlimeWorksUpdate/sw.dmg',
        appPath: '/Applications/史莱姆工坊.app',
        mainPid: 4321,
      );
      expect(script, startsWith('#!/bin/bash'));
      expect(script, contains("DMG='/tmp/SlimeWorksUpdate/sw.dmg'"));
      expect(script, contains("APP='/Applications/史莱姆工坊.app'"));
      expect(script, contains('PID=4321'));
      // 关键流程步骤都在
      expect(script, contains('kill -0')); // 等主进程退出
      expect(script, contains('hdiutil attach'));
      expect(script, contains('ditto'));
      expect(script, contains('open -b'));
      expect(script, contains('CFBundleVersion')); // 版本回退保护
    });

    test('路径含单引号时正确转义，不破坏脚本', () {
      final script = MacosUpdateInstaller.buildInstallerScript(
        dmgPath: "/tmp/o'brien/sw.dmg",
        appPath: "/Applications/my app'.app",
        mainPid: 1,
      );
      expect(script, contains(r"DMG='/tmp/o'\''brien/sw.dmg'"));
      expect(script, contains(r"APP='/Applications/my app'\''.app'"));
    });
  });

  group('WindowsUpdateInstaller.buildInstallerScript', () {
    test('脚本包含等待→静默安装→重启骨架与注入值', () {
      final script = WindowsUpdateInstaller.buildInstallerScript(
        setupPath:
            r"C:\Users\me\AppData\Local\Temp\SlimeWorksUpdate\update_setup.exe",
        currentExe: r"C:\Users\me\AppData\Local\Programs\SlimeWorks\史莱姆工坊.exe",
        mainPid: 4321,
      );
      expect(
        script,
        contains(
          r"'C:\Users\me\AppData\Local\Temp\SlimeWorksUpdate\update_setup.exe'",
        ),
      );
      expect(
        script,
        contains(r"'C:\Users\me\AppData\Local\Programs\SlimeWorks\史莱姆工坊.exe'"),
      );
      expect(script, contains(r'$Pid_ = 4321'));
      // 关键流程步骤：等主进程退出 → 静默参数 → 拉起 → 清理自身
      expect(script, contains('Get-Process -Id \$Pid_'));
      expect(script, contains('/VERYSILENT'));
      expect(script, contains('Stop-Process'));
      expect(script, contains('Start-Process'));
      expect(script, contains('Remove-Item'));
    });

    test('就地安装：/DIR 锁定当前安装目录，并显式关闭占用文件的进程', () {
      final script = WindowsUpdateInstaller.buildInstallerScript(
        setupPath: r"C:\Temp\SlimeWorksUpdate\update_setup.exe",
        currentExe:
            r"C:\Users\me\AppData\Local\Programs\SlimeWorks\slime_works.exe",
        mainPid: 4321,
      );
      // 安装目录必须由当前 exe 推导，而不是依赖 Inno 的默认目录：
      // 装到别的目录会出现「重启后跑的还是旧 exe」
      expect(script, contains(r'$InstallDir = Split-Path -Parent $Exe'));
      expect(script, contains(r'/DIR=`"$InstallDir`"'));
      // 静默模式下必须显式开启关停占用文件的进程，否则 0 退出码也可能是没替换
      expect(script, contains('/CLOSEAPPLICATIONS'));
      expect(script, contains('/FORCECLOSEAPPLICATIONS'));
      // 重启只由本脚本负责，避免 Inno 再拉起一份重复实例
      expect(script, contains('/NORESTARTAPPLICATIONS'));
      // 保留 Inno 安装日志，失败后能回查是哪一步被跳过
      expect(script, contains('/LOG='));
    });

    test('安装后校验构建号前进，未生效时重启旧版本而不是留下空窗', () {
      final script = WindowsUpdateInstaller.buildInstallerScript(
        setupPath: r'C:\Temp\SlimeWorksUpdate\update_setup.exe',
        currentExe:
            r'C:\Users\me\AppData\Local\Programs\SlimeWorks\slime_works.exe',
        mainPid: 4321,
      );
      expect(script, contains(r'function Get-ExeBuild'));
      expect(script, contains(r'$OldBuild = Get-ExeBuild $Exe'));
      expect(script, contains(r'$NewBuild = Get-ExeBuild $Exe'));
      // 构建号没有前进 = 安装未生效，必须拉起旧版本并记失败
      expect(script, contains(r'$NewBuild -le $OldBuild'));
      expect(script, contains('安装未生效'));
      // 安装器返回非 0 时同样要恢复旧版本，避免应用直接消失
      expect(script, contains('安装失败，保持原版本'));
    });

    test('按期望构建号和 ProductVersion 判断安装是否真正生效', () {
      final script = WindowsUpdateInstaller.buildInstallerScript(
        setupPath: r'C:\Temp\SlimeWorksUpdate\update_setup.exe',
        currentExe:
            r'C:\Users\me\AppData\Local\Programs\SlimeWorks\slime_works.exe',
        mainPid: 4321,
        expectedBuildCode: 277,
        expectedBuildNumber: '20261204.666f16d',
      );
      expect(script, contains(r'$ExpectedBuild = 277'));
      expect(script, contains('ProductVersion'));
      expect(script, contains(r'$NewBuild -lt $ExpectedBuild'));
      // exe 换了但 Flutter 产物仍旧时，关于页仍会显示旧构建号
      expect(script, contains(r'$ExpectedBuildNumber'));
      expect(script, contains(r'data\app.so'));
      expect(script, contains('Test-AppSnapshot'));
      // 安装失败要留下可读的结果文件，并明确提示，而不是静默拉起旧版
      expect(script, contains('result.json'));
      expect(script, contains(r'success = $Success'));
      expect(script, contains(r'Write-Result $false $Reason'));
      expect(script, contains('MessageBox'));
    });

    test('受限目录不自动提权运行 TEMP 安装包，避免校验后被替换', () {
      final script = WindowsUpdateInstaller.buildInstallerScript(
        setupPath: r'C:\Temp\SlimeWorksUpdate\update_setup.exe',
        currentExe: r'C:\Program Files\SlimeWorks\slime_works.exe',
        mainPid: 4321,
        expectedBuildCode: 277,
      );
      expect(script, contains('Clear-ReadOnlyAttributes'));
      expect(script, contains('Test-InstallDirWritable'));
      expect(script, contains(r"Open($Exe, 'Open', 'ReadWrite', 'None')"));
      expect(script, contains(r'/DIR=`"$InstallDir`"'));
      expect(script, isNot(contains('-Verb RunAs')));
      expect(script, isNot(contains('usedElevation')));
      expect(script, contains('手动右键以管理员身份运行安装包'));
    });

    test('按程序名清理历史目录中的残留实例，避免重启后仍运行旧版本', () {
      final script = WindowsUpdateInstaller.buildInstallerScript(
        setupPath: r'C:\Temp\SlimeWorksUpdate\update_setup.exe',
        currentExe:
            r'C:\Users\me\AppData\Local\Programs\SlimeWorks\slime_works.exe',
        mainPid: 4321,
        expectedBuildCode: 381,
      );
      expect(script, contains("Get-Process -Name 'slime_works'"));
      expect(script, contains(r'$Pid_'));
      expect(script, contains(r'Stop-InstallDirProcesses $InstallDir'));
      expect(script, contains('GetPathRoot'));
    });

    test('更新后先结束本次启动的新实例再重试，避免多实例与文件占用', () {
      final script = WindowsUpdateInstaller.buildInstallerScript(
        setupPath: r'C:\Temp\SlimeWorksUpdate\update_setup.exe',
        currentExe: r'C:\Users\me\AppData\Local\SlimeWorks\slime_works.exe',
        mainPid: 4321,
      );
      expect(script, contains('Stop-AppProcesses'));
      expect(script, contains('Wait-AppProcessesStopped'));
    });

    test('Windows 原生入口强制单实例并唤醒已有主窗口', () {
      final mainCpp = File('windows/runner/main.cpp').readAsStringSync();
      expect(mainCpp, contains('CreateMutexW'));
      expect(mainCpp, contains('ERROR_ALREADY_EXISTS'));
      expect(mainCpp, contains('SW_RESTORE'));
    });

    test('Windows 自带无 PowerShell 依赖的更新接力器并纳入构建', () {
      final cmake = File('windows/runner/CMakeLists.txt').readAsStringSync();
      final relay = File('windows/runner/update_relay.cpp').readAsStringSync();
      final installer = File(
        'lib/core/services/windows_update_installer.dart',
      ).readAsStringSync();
      expect(cmake, contains('add_executable(slime_update_relay WIN32'));
      expect(
        cmake,
        contains('add_dependencies(\${BINARY_NAME} slime_update_relay)'),
      );
      expect(relay, contains('relay-started.json'));
      expect(relay, contains('VerifySha256'));
      expect(relay, contains('SnapshotAccepted'));
      expect(relay, contains('IsVolumeRoot'));
      expect(relay, contains('WaitForMainProcess(options.main_pid)'));
      expect(relay, isNot(contains('L"runas"')));
      expect(installer, isNot(contains('mode: ProcessStartMode.detached')));
      expect(installer, contains('relay-started.json'));
      expect(installer, contains('reportPreviousAttempt'));
    });

    test('Inno 不使用 AppMutex 阻塞静默更新，进程关闭由安装步骤负责', () {
      final iss = File('windows/packaging/exe/inno_setup.iss').readAsStringSync();
      // AppMutex 会在 taskkill 之前弹出“应用正在运行”，静默更新可能因此中止。
      expect(iss, isNot(contains('AppMutex=')));
      expect(iss, contains('CurStepChanged'));
      expect(iss, contains('/F /IM slime_works.exe /T'));
    });

    test('主动退出只销毁一次托盘图标，避免重复清理', () async {
      const channel = MethodChannel('tray_manager');
      var destroyCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'destroy') destroyCalls++;
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final service = SystemTrayService();
      await service.prepareForExit();
      await service.prepareForExit();

      expect(destroyCalls, 1);
    });

    test('路径含单引号时按 PowerShell 规则转义，不破坏脚本', () {
      final script = WindowsUpdateInstaller.buildInstallerScript(
        setupPath: r"C:\o'brien\update_setup.exe",
        currentExe: r"C:\my app'\app.exe",
        mainPid: 1,
      );
      expect(script, contains(r"'C:\o''brien\update_setup.exe'"));
      expect(script, contains(r"'C:\my app''\app.exe'"));
    });
  });
}
