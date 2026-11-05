#!/usr/bin/env ruby
# frozen_string_literal: true

require 'rubygems'
root = File.expand_path('..', __dir__)
Gem.use_paths(File.join(root, 'vendor/gems'), [File.join(root, 'vendor/gems'), *Gem.path])
require 'xcodeproj'

project = Xcodeproj::Project.open(File.join(root, 'MacClipboard.xcodeproj'))
app = project.targets.find { |target| target.product_type == 'com.apple.product-type.application' }
raise 'Application target not found' unless app

([project] + project.targets).each do |owner|
  release = owner.build_configurations.find { |config| config.name == 'Release' }
  raise "Release configuration not found for #{owner}" unless release
  store = owner.add_build_configuration('AppStore', :release)
  store.build_settings = Marshal.load(Marshal.dump(release.build_settings))
  store.base_configuration_reference = release.base_configuration_reference
end

settings = app.build_configurations.find { |config| config.name == 'AppStore' }.build_settings
settings['CODE_SIGN_ENTITLEMENTS'] = 'XcodeSupport/App/AppStore.entitlements'
settings['INFOPLIST_KEY_LSApplicationCategoryType'] = 'public.app-category.productivity'
settings['ENABLE_APP_SANDBOX'] = 'YES'
settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = '$(inherited) APP_STORE'
settings['EXCLUDED_SOURCE_FILE_NAMES'] = '$(inherited) local-llm-supervisor'
settings['INFOPLIST_FILE'] = 'XcodeSupport/AppStore/Info.plist'

source_paths = ['Sources/MacClipboardApp/Lookup/SelectionServicesProvider.swift',
                'Sources/MacClipboardApp/Lookup/NativeMLXTranslationRuntime.swift',
                'Sources/MacClipboardApp/Lookup/Plamo3Model.swift',
                'Sources/MacClipboardApp/Lookup/Plamo3Tokenizer.swift']
source_paths.each do |path|
  next unless File.file?(File.join(root, path))
  source = project.files.find { |file| file.path == path } || project.main_group.new_file(path)
  app.source_build_phase.add_file_reference(source) unless app.source_build_phase.files_references.include?(source)
end

packages = [
  ['https://github.com/ml-explore/mlx-swift-lm', '3.32.3', ['MLXLLM', 'MLXLMCommon']],
  ['https://github.com/ml-explore/mlx-swift', '0.32.3', ['MLX']],
  ['https://github.com/huggingface/swift-transformers', '1.3.3', ['Tokenizers', 'Hub']]
]
packages.each do |url, version, products|
  reference = project.root_object.package_references.find { |item| item.repositoryURL == url }
  unless reference
    reference = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
    reference.repositoryURL = url
    project.root_object.package_references << reference
  end
  reference.requirement = { 'kind' => 'exactVersion', 'version' => version }
  products.each do |name|
    dependency = app.package_product_dependencies.find { |item| item.product_name == name }
    unless dependency
      dependency = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
      dependency.product_name = name
      dependency.package = reference
      app.package_product_dependencies << dependency
    end
    unless app.frameworks_build_phase.files.any? { |item| item.product_ref == dependency }
      build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
      build_file.product_ref = dependency
      app.frameworks_build_phase.files << build_file
    end
  end
end

info = Xcodeproj::Plist.read_from_path(File.join(root, 'XcodeSupport/App/Info.plist'))
info['NSServices'] = [
  ['Translate with MacClipboard', 'translateSelection'],
  ['Search Google with MacClipboard', 'searchSelection']
].map do |title, selector|
  { 'NSMenuItem' => { 'default' => title }, 'NSMessage' => selector,
    'NSPortName' => 'MacClipboard', 'NSSendTypes' => ['public.utf8-plain-text'],
    'NSRequiredContext' => {} }
end
Xcodeproj::Plist.write_to_path(info, File.join(root, 'XcodeSupport/AppStore/Info.plist'))

privacy_path = 'XcodeSupport/AppStore/PrivacyInfo.xcprivacy'
notices_path = 'XcodeSupport/AppStore/ThirdPartyNotices.txt'
notices = project.files.find { |file| file.path == notices_path } || project.main_group.new_file(notices_path)
app.resources_build_phase.add_file_reference(notices) unless app.resources_build_phase.files_references.include?(notices)
privacy = project.files.find { |file| file.path == privacy_path } || project.main_group.new_file(privacy_path)
app_privacy_path = 'XcodeSupport/AppStore/App/PrivacyInfo.xcprivacy'
app_privacy = project.files.find { |file| file.path == app_privacy_path } || project.main_group.new_file(app_privacy_path)
app.resources_build_phase.remove_file_reference(privacy)
project.targets.each do |target|
  next unless [app, *app.dependencies.map(&:target)].include?(target)
  next unless ['com.apple.product-type.application', 'com.apple.product-type.app-extension',
               'com.apple.product-type.xpc-service'].include?(target.product_type)
  manifest = target == app ? app_privacy : privacy
  unless target.resources_build_phase.files_references.include?(manifest)
    target.resources_build_phase.add_file_reference(manifest)
  end
end

project.save
scheme = Xcodeproj::XCScheme.new
scheme.configure_with_targets(app, nil, launch_target: true)
scheme.launch_action.build_configuration = 'AppStore'
scheme.profile_action.build_configuration = 'AppStore'
scheme.archive_action.build_configuration = 'AppStore'
scheme.save_as(project.path, 'MacClipboard-AppStore', true)
puts 'Configured MacClipboard-AppStore (sandbox compatibility testing required before submission).'
