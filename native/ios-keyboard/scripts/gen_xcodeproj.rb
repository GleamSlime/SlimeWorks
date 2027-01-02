#!/usr/bin/env ruby
# frozen_string_literal: true
#
# 生成独立的 SlimeWorksKeyboard.xcodeproj（纯源码、无 CocoaPods 依赖）。
# 仅使用 ruby xcodeproj gem：`gem install xcodeproj`（开发机已内置 1.21.0）。
#
# 用法：ruby native/ios-keyboard/scripts/gen_xcodeproj.rb

require 'xcodeproj'
require 'fileutils'

ROOT = File.expand_path('..', __dir__)
PROJECT_NAME = 'SlimeWorksKeyboard'
PROJECT_PATH = File.join(ROOT, "#{PROJECT_NAME}.xcodeproj")
TARGET_NAME = 'SlimeWorksKeyboard'
BUNDLE_ID = 'com.gleamslime.works.ime.ios.keyboard'
DEPLOYMENT_TARGET = '16.0'

FileUtils.rm_rf(PROJECT_PATH)
project = Xcodeproj::Project.new(PROJECT_PATH)
project.root_object.attributes['LastSwiftUpdateCheck'] = '1600'
project.root_object.attributes['LastUpgradeCheck'] = '1600'

target = project.new_target(:app_extension, TARGET_NAME, :ios, DEPLOYMENT_TARGET)

# 1) Swift 源码：SlimeWorksKeyboard/Sources/*.swift 全部加入编译
sources_dir = File.join(ROOT, 'SlimeWorksKeyboard/Sources')
sources_group = project.main_group.new_group('Sources', 'SlimeWorksKeyboard/Sources')
Dir.children(sources_dir).select { |f| f.end_with?('.swift') }.sort.each do |file|
  ref = sources_group.new_reference(file)
  target.add_file_references([ref])
end

# 2) 主题 JSON：只读引用 native/shared/themes（单一来源），构建时拷入 .appex 根目录
themes_group = project.main_group.new_group('SharedThemes', '../shared/themes')
%w[slime_works.json black_cat_pink.json].each do |file|
  ref = themes_group.new_reference(file)
  target.resources_build_phase.add_file_reference(ref)
end

# 3) Resources（lite 词库格式示例，不参与运行时加载）
resources_dir = File.join(ROOT, 'SlimeWorksKeyboard/Resources')
resources_group = project.main_group.new_group('Resources', 'SlimeWorksKeyboard/Resources')
Dir.children(resources_dir).sort.each do |file|
  ref = resources_group.new_reference(file)
  target.resources_build_phase.add_file_reference(ref)
end

# 4) Info.plist / entitlements 仅作为工程引用，不加入 Copy Bundle Resources
config_group = project.main_group.new_group('Config', 'SlimeWorksKeyboard')
config_group.new_reference('Info.plist')
config_group.new_reference('SlimeWorksKeyboard.entitlements')

project.build_configurations.each do |config|
  config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = DEPLOYMENT_TARGET
  config.build_settings['SWIFT_VERSION'] = '5.0'
  config.build_settings['TARGETED_DEVICE_FAMILY'] = '1,2'
  config.build_settings['SDKROOT'] = 'iphoneos'
  config.build_settings['ENABLE_USER_SCRIPT_SANDBOXING'] = 'YES'
  config.build_settings['CLANG_ENABLE_MODULES'] = 'YES'
end

target.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => BUNDLE_ID,
    'PRODUCT_NAME' => '$(TARGET_NAME)',
    'INFOPLIST_FILE' => 'SlimeWorksKeyboard/Info.plist',
    'GENERATE_INFOPLIST_FILE' => 'NO',
    'CODE_SIGN_ENTITLEMENTS' => 'SlimeWorksKeyboard/SlimeWorksKeyboard.entitlements',
    'CODE_SIGN_STYLE' => 'Automatic',
    'IPHONEOS_DEPLOYMENT_TARGET' => DEPLOYMENT_TARGET,
    'TARGETED_DEVICE_FAMILY' => '1,2',
    'SWIFT_VERSION' => '5.0',
    'SWIFT_OPTIMIZATION_LEVEL' => config.name == 'Debug' ? '-Onone' : '-O',
    'MARKETING_VERSION' => '1.0.0',
    'CURRENT_PROJECT_VERSION' => '1',
    'APPLICATION_EXTENSION_API_ONLY' => 'YES',
    'SKIP_INSTALL' => 'NO',
    'DEAD_CODE_STRIPPING' => 'YES',
    'ENABLE_USER_SCRIPT_SANDBOXING' => 'YES',
    'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
  )
  # 真机签名时由使用者通过 xcodebuild DEVELOPMENT_TEAM=... 覆盖；默认留空。
  config.build_settings['DEVELOPMENT_TEAM'] = ''
end

# 5) 共享 Scheme（xcodebuild -scheme SlimeWorksKeyboard 可直接构建）
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target)
scheme.save_as(PROJECT_PATH, TARGET_NAME, true)

# 6) 可选：可视化冒烟 Harness（独立 App target，复用同一批 Sources + Harness/，不嵌入 appex，不属于扩展产物）
harness = project.new_target(:application, 'SlimeWorksKeyboardHarness', :ios, DEPLOYMENT_TARGET)
sources_group.children.each do |ref|
  harness.add_file_references([ref]) if ref.path.to_s.end_with?('.swift')
end
harness_group = project.main_group.new_group('Harness', 'Harness')
%w[AppDelegate.swift HarnessViewController.swift].each do |file|
  ref = harness_group.new_reference(file)
  harness.add_file_references([ref])
end
themes_group.children.each do |ref|
  harness.resources_build_phase.add_file_reference(ref)
end
resources_group.children.each do |ref|
  harness.resources_build_phase.add_file_reference(ref)
end
harness.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => "#{BUNDLE_ID}.harness",
    'PRODUCT_NAME' => 'SlimeHarness',
    'INFOPLIST_FILE' => 'Harness/Info.plist',
    'GENERATE_INFOPLIST_FILE' => 'NO',
    'CODE_SIGN_STYLE' => 'Automatic',
    'DEVELOPMENT_TEAM' => '',
    'IPHONEOS_DEPLOYMENT_TARGET' => DEPLOYMENT_TARGET,
    'TARGETED_DEVICE_FAMILY' => '1',
    'SWIFT_VERSION' => '5.0',
    'SWIFT_OPTIMIZATION_LEVEL' => config.name == 'Debug' ? '-Onone' : '-O',
    'MARKETING_VERSION' => '1.0.0',
    'CURRENT_PROJECT_VERSION' => '1',
    'ENABLE_USER_SCRIPT_SANDBOXING' => 'YES',
    'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/Frameworks']
  )
end
# 7) iOS 分享扩展（P1）：把分享面板的文本/链接快捷写入 App Group 剪切板缓存，嵌入 Harness 便签应用便于验证
share = project.new_target(:app_extension, 'SlimeWorksShare', :ios, DEPLOYMENT_TARGET)
share_group = project.main_group.new_group('ShareExtension', 'ShareExtension')
share_group.new_reference('Info.plist')
share_group.new_reference('SlimeWorksShare.entitlements')
sources_group.children.each do |ref|
  share.add_file_references([ref]) if ref.path.to_s == 'SharedContracts.swift'
end
share_sources_group = project.main_group.new_group('ShareSources', 'ShareExtension')
share_controller_ref = share_sources_group.new_reference('ShareViewController.swift')
share.add_file_references([share_controller_ref])
share.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => "#{BUNDLE_ID}.harness.share",
    'PRODUCT_NAME' => 'SlimeWorksShare',
    'PRODUCT_MODULE_NAME' => 'SlimeWorksShare',
    'INFOPLIST_FILE' => 'ShareExtension/Info.plist',
    'GENERATE_INFOPLIST_FILE' => 'NO',
    'CODE_SIGN_ENTITLEMENTS' => 'ShareExtension/SlimeWorksShare.entitlements',
    'CODE_SIGN_STYLE' => 'Automatic',
    'DEVELOPMENT_TEAM' => '',
    'IPHONEOS_DEPLOYMENT_TARGET' => DEPLOYMENT_TARGET,
    'TARGETED_DEVICE_FAMILY' => '1',
    'SWIFT_VERSION' => '5.0',
    'SWIFT_OPTIMIZATION_LEVEL' => config.name == 'Debug' ? '-Onone' : '-O',
    'MARKETING_VERSION' => '1.0.0',
    'CURRENT_PROJECT_VERSION' => '1',
    'APPLICATION_EXTENSION_API_ONLY' => 'YES',
    'SKIP_INSTALL' => 'YES',
    'ENABLE_USER_SCRIPT_SANDBOXING' => 'YES'
  )
end
embed_phase = harness.new_copy_files_build_phase('Embed App Extensions')
embed_phase.dst_subfolder_spec = '13'
embed_ref = embed_phase.add_file_reference(share.product_reference)
embed_ref.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
harness.add_dependency(share)
harness.build_configurations.each do |config|
  config.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'Harness/SlimeHarness.entitlements'
end

harness_scheme = Xcodeproj::XCScheme.new
harness_scheme.add_build_target(harness)
harness_scheme.add_build_target(share)
harness_scheme.set_launch_target(harness)
harness_scheme.save_as(PROJECT_PATH, 'SlimeWorksKeyboardHarness', true)

project.save

puts "已生成 #{PROJECT_PATH}"
puts "目标：#{TARGET_NAME}（appex，bundle id #{BUNDLE_ID}，最低 iOS #{DEPLOYMENT_TARGET}）"
puts "Swift 源文件：#{Dir.children(sources_dir).count { |f| f.end_with?('.swift') }} 个"
puts "可选 Harness：SlimeWorksKeyboardHarness（App，bundle id #{BUNDLE_ID}.harness，仅用于模拟器可视化冒烟）"
