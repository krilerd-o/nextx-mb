# Adds the NextxWidgets Widget Extension target to ios/Runner.xcodeproj (idempotent).
#   gem install xcodeproj && ruby tool/add_ios_widget_target.rb
require 'xcodeproj'

root = File.expand_path('../ios', __dir__)
project = Xcodeproj::Project.open(File.join(root, 'Runner.xcodeproj'))
NAME = 'NextxWidgets'
BUNDLE = 'com.moai.nextt.mobile.NextxWidgets'

if project.targets.any? { |t| t.name == NAME }
  puts "#{NAME} already exists — nothing to do"
  exit 0
end

runner = project.targets.find { |t| t.name == 'Runner' } or abort 'Runner target not found'
widget = project.new_target(:app_extension, NAME, :ios, '17.0', nil, :swift)

group = project.main_group.find_subpath(NAME, true)
group.set_source_tree('<group>')
group.set_path(NAME)

%w[NextxWidgets.swift NextxCharts.swift NextxCards.swift].each do |f|
  widget.source_build_phase.add_file_reference(group.new_reference(f))
end
fonts = group.new_reference('Fonts')
fonts.last_known_file_type = 'folder'
widget.resources_build_phase.add_file_reference(fonts)
%w[Info.plist NextxWidgets.entitlements README.md].each { |f| group.new_reference(f) }
xc_debug = group.new_reference('NextxWidgets-Debug.xcconfig')
xc_release = group.new_reference('NextxWidgets-Release.xcconfig')

# frameworks the widget links (system, weak where newer than the app's 15.5)
%w[WidgetKit SwiftUI].each do |fw|
  ref = project.frameworks_group.new_file("System/Library/Frameworks/#{fw}.framework", :sdk_root)
  widget.frameworks_build_phase.add_file_reference(ref)
end

widget.build_configurations.each do |c|
  release = c.name != 'Debug'
  c.base_configuration_reference = release ? xc_release : xc_debug
  s = c.build_settings
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['PRODUCT_BUNDLE_IDENTIFIER'] = BUNDLE
  s['INFOPLIST_FILE'] = "#{NAME}/Info.plist"
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s['INFOPLIST_KEY_CFBundleDisplayName'] = 'MOAI NEXT'
  s['CODE_SIGN_ENTITLEMENTS'] = "#{NAME}/#{NAME}.entitlements"
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
  s['SWIFT_VERSION'] = '5.0'
  s['TARGETED_DEVICE_FAMILY'] = '1,2'
  s['MARKETING_VERSION'] = '$(FLUTTER_BUILD_NAME)'
  s['CURRENT_PROJECT_VERSION'] = '$(FLUTTER_BUILD_NUMBER)'
  s['SKIP_INSTALL'] = 'YES'
  s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
  s['SWIFT_EMIT_LOC_STRINGS'] = 'YES'
  s['ENABLE_BITCODE'] = 'NO'
  s.delete('CODE_SIGN_IDENTITY') if s['CODE_SIGN_IDENTITY'] == ''
  s['SWIFT_OPTIMIZATION_LEVEL'] = release ? '-O' : '-Onone'
end

# Runner embeds the extension; the Embed phase must run before "Thin Binary" (else Xcode reports a cycle)
runner.add_dependency(widget)
embed = runner.new_copy_files_build_phase('Embed Foundation Extensions')
embed.symbol_dst_subfolder_spec = :plug_ins
bf = embed.add_file_reference(widget.product_reference)
bf.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
runner.build_phases.delete(embed)
thin = runner.build_phases.index { |p| p.respond_to?(:name) && p.name == 'Thin Binary' } || runner.build_phases.length
runner.build_phases.insert(thin, embed)

project.save
puts "Added #{NAME} (#{BUNDLE}) and embedded it in Runner"
