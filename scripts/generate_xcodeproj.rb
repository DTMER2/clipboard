#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'
require 'pathname'
require 'rubygems'

ROOT = File.expand_path('..', __dir__)
LOCAL_GEM_HOME = File.join(ROOT, 'vendor/gems')
Gem.use_paths(LOCAL_GEM_HOME, [LOCAL_GEM_HOME, *Gem.path])

require 'xcodeproj'
require 'xcodeproj/scheme'

PROJECT_NAME = 'MacClipboard'
PROJECT_PATH = File.join(ROOT, "#{PROJECT_NAME}.xcodeproj")

FileUtils.rm_rf(PROJECT_PATH)
project = Xcodeproj::Project.new(PROJECT_PATH)
project.root_object.attributes['LastUpgradeCheck'] = '1600'
project.root_object.attributes['LastSwiftUpdateCheck'] = '1600'

sources_group = project.main_group.find_subpath('Sources', true)
tests_group = project.main_group.find_subpath('Tests', true)
support_group = project.main_group.find_subpath('XcodeSupport', true)
scripts_group = project.main_group.find_subpath('scripts', true)

reference_cache = {}

def add_swift_files(project:, target:, group:, glob:, cache:)
  root = Pathname.new(ROOT)
  Dir.glob(File.join(ROOT, glob)).sort.each do |absolute_path|
    next unless absolute_path.end_with?('.swift')

    relative = Pathname.new(absolute_path).relative_path_from(root).to_s
    file_ref = cache[relative] ||= group.new_file(relative)
    target.source_build_phase.add_file_reference(file_ref, true)
  end
end

def apply_project_settings(project)
  project.build_configurations.each do |config|
    config.build_settings['MACOSX_DEPLOYMENT_TARGET'] = '14.0'
    config.build_settings['SWIFT_VERSION'] = '6.0'
    config.build_settings['SDKROOT'] = 'macosx'
    config.build_settings['CODE_SIGN_STYLE'] = 'Automatic'
    config.build_settings['DEVELOPMENT_TEAM'] = ''
    config.build_settings['ENABLE_USER_SCRIPT_SANDBOXING'] = 'NO'
  end
end

def apply_target_settings(target, settings)
  target.build_configurations.each do |config|
    settings.each do |key, value|
      config.build_settings[key] = value
    end
  end
end

apply_project_settings(project)

core_target = project.new_target(:static_library, 'ClipboardCore', :osx, '14.0')
app_target = project.new_target(:application, 'MacClipboardApp', :osx, '14.0')
widget_target = project.new_target(:app_extension, 'ClipboardWidgetExtension', :osx, '14.0')
helper_target = project.new_target(:xpc_service, 'ClipboardCopyHelper', :osx, '14.0')
test_target = project.new_target(:unit_test_bundle, 'ClipboardCoreTests', :osx, '14.0')

common_target_settings = {
  'SWIFT_VERSION' => '6.0',
  'MACOSX_DEPLOYMENT_TARGET' => '14.0',
  'CODE_SIGN_STYLE' => 'Automatic',
  'DEVELOPMENT_TEAM' => '',
  'CLANG_ENABLE_MODULES' => 'YES'
}

apply_target_settings(core_target, common_target_settings.merge(
  'PRODUCT_BUNDLE_IDENTIFIER' => 'com.example.macclipboard.core',
  'DEFINES_MODULE' => 'YES',
  'MACH_O_TYPE' => 'staticlib',
  'SKIP_INSTALL' => 'YES',
  'GENERATE_INFOPLIST_FILE' => 'YES'
))

apply_target_settings(app_target, common_target_settings.merge(
  'PRODUCT_BUNDLE_IDENTIFIER' => 'com.example.macclipboard',
  'INFOPLIST_FILE' => 'XcodeSupport/App/Info.plist',
  'CODE_SIGN_ENTITLEMENTS' => 'XcodeSupport/App/App.entitlements',
  'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/../Frameworks', '@executable_path/../PlugIns'],
  'PRODUCT_NAME' => 'MacClipboardApp',
  'ENABLE_HARDENED_RUNTIME' => 'NO'
))

apply_target_settings(widget_target, common_target_settings.merge(
  'PRODUCT_BUNDLE_IDENTIFIER' => 'com.example.macclipboard.widget',
  'INFOPLIST_FILE' => 'XcodeSupport/Widget/Info.plist',
  'CODE_SIGN_ENTITLEMENTS' => 'XcodeSupport/Widget/Widget.entitlements',
  'APPLICATION_EXTENSION_API_ONLY' => 'YES',
  'SKIP_INSTALL' => 'YES',
  'PRODUCT_NAME' => 'ClipboardWidgetExtension'
))

apply_target_settings(helper_target, common_target_settings.merge(
  'PRODUCT_BUNDLE_IDENTIFIER' => 'com.example.macclipboard.copyhelper',
  'INFOPLIST_FILE' => 'XcodeSupport/XPC/Info.plist',
  'CODE_SIGN_ENTITLEMENTS' => 'XcodeSupport/XPC/XPC.entitlements',
  'SKIP_INSTALL' => 'YES',
  'PRODUCT_NAME' => 'ClipboardCopyHelper'
))

apply_target_settings(test_target, common_target_settings.merge(
  'PRODUCT_BUNDLE_IDENTIFIER' => 'com.example.macclipboard.tests',
  'GENERATE_INFOPLIST_FILE' => 'YES',
  'BUNDLE_LOADER' => '$(TEST_HOST)',
  'TEST_HOST' => '$(BUILT_PRODUCTS_DIR)/MacClipboardApp.app/Contents/MacOS/MacClipboardApp'
))

add_swift_files(project: project, target: core_target, group: sources_group, glob: 'Sources/ClipboardCore/**/*.swift', cache: reference_cache)
add_swift_files(project: project, target: app_target, group: sources_group, glob: 'Sources/MacClipboardApp/**/*.swift', cache: reference_cache)
add_swift_files(project: project, target: widget_target, group: sources_group, glob: 'Sources/ClipboardWidgetExtension/**/*.swift', cache: reference_cache)
add_swift_files(project: project, target: helper_target, group: sources_group, glob: 'Sources/ClipboardCopyHelper/**/*.swift', cache: reference_cache)
add_swift_files(project: project, target: test_target, group: tests_group, glob: 'Tests/ClipboardCoreTests/**/*.swift', cache: reference_cache)

[app_target, widget_target, helper_target, test_target].each do |target|
  target.add_dependency(core_target)
  target.frameworks_build_phase.add_file_reference(core_target.product_reference, true)
end

app_target.add_dependency(widget_target)
app_target.add_dependency(helper_target)

embed_extensions_phase = app_target.new_copy_files_build_phase('Embed App Extensions')
embed_extensions_phase.symbol_dst_subfolder_spec = :plug_ins
embedded_widget = embed_extensions_phase.add_file_reference(widget_target.product_reference, true)
embedded_widget.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }

embed_xpc_phase = app_target.new_copy_files_build_phase('Embed XPC Services')
embed_xpc_phase.symbol_dst_subfolder_spec = :products_directory
embed_xpc_phase.dst_path = '$(CONTENTS_FOLDER_PATH)/XPCServices'
embedded_xpc = embed_xpc_phase.add_file_reference(helper_target.product_reference, true)
embedded_xpc.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }

support_group.new_file('XcodeSupport/App/Info.plist')
support_group.new_file('XcodeSupport/App/App.entitlements')
support_group.new_file('XcodeSupport/Widget/Info.plist')
support_group.new_file('XcodeSupport/Widget/Widget.entitlements')
support_group.new_file('XcodeSupport/XPC/Info.plist')
support_group.new_file('XcodeSupport/XPC/XPC.entitlements')

supervisor_ref = scripts_group.new_file('scripts/local-llm-supervisor')
app_target.resources_build_phase.add_file_reference(supervisor_ref, true)

runtime_phase = app_target.new_shell_script_build_phase('Copy Local LLM Runtime')
runtime_phase.shell_script = <<~'SH'
  set -euo pipefail

  RUNTIME_SRC="${PROJECT_DIR}/LocalLLMRuntime"
  RUNTIME_DST="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}/LocalLLMRuntime"

  if [ -x "${RUNTIME_SRC}/bin/python3" ] && [ -f "${RUNTIME_SRC}/.macclipboard-runtime-ready" ]; then
    rm -rf "${RUNTIME_DST}"
    mkdir -p "$(dirname "${RUNTIME_DST}")"
    ditto "${RUNTIME_SRC}" "${RUNTIME_DST}"
  elif [ "${CONFIGURATION}" = "Release" ]; then
    echo "error: LocalLLMRuntime is missing or incomplete. Run scripts/build-local-llm-runtime before archiving the distribution build."
    exit 1
  else
    echo "warning: LocalLLMRuntime is missing. Local LLM auto-start will use MACCLIPBOARD_LLM_PYTHON or system python for this debug build."
  fi
SH
runtime_phase.input_paths = ['$(PROJECT_DIR)/LocalLLMRuntime']
runtime_phase.output_paths = ['$(TARGET_BUILD_DIR)/$(FRAMEWORKS_FOLDER_PATH)/LocalLLMRuntime']

project.save

app_scheme = Xcodeproj::XCScheme.new
app_scheme.configure_with_targets(app_target, test_target, launch_target: true)
app_scheme.save_as(project.path, 'MacClipboardApp', true)

test_scheme = Xcodeproj::XCScheme.new
test_scheme.configure_with_targets(app_target, test_target, launch_target: false)
test_scheme.save_as(project.path, 'ClipboardCoreTests', true)

puts "Generated #{PROJECT_PATH}"
