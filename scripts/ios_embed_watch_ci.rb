# CI only (iOS Dev TestFlight, include_watch=true): attaches the AlrtWatch
# watchOS app to the checked-out Runner project AND embeds it in the TEST
# iPhone app, signed with the given profile. Changes the runner's working copy
# only; nothing is committed. Needs the xcodeproj gem.
#
#   ruby scripts/ios_embed_watch_ci.rb "<watch profile name>"
require 'xcodeproj'

profile = ARGV[0] or abort('usage: ios_embed_watch_ci.rb <watch profile name>')
PROJECT = 'frontend/ios/Runner.xcodeproj'
BUNDLE = 'com.safetyalrt.alrt.dev.watchkitapp'
COMPANION = 'com.safetyalrt.alrt.dev'

proj = Xcodeproj::Project.open(PROJECT)
runner = proj.targets.find { |t| t.name == 'Runner' } or abort('Runner target not found')
abort('AlrtWatch already attached') if proj.targets.any? { |t| t.name == 'AlrtWatch' }

watch = proj.new_target(:application, 'AlrtWatch', :watchos, '9.0')

group = proj.main_group.new_group('AlrtWatch', 'AlrtWatch')
sources = %w[AlrtWatchApp.swift GlanceModel.swift GlanceView.swift].map { |f| group.new_file(f) }
watch.add_file_references(sources)
group.new_file('Info.plist')
xcconfig = group.new_file('Watch.xcconfig')
assets = group.new_file('Assets.xcassets')
watch.resources_build_phase.add_file_reference(assets)

# Every project configuration (Debug-dev, Release-dev, ...) gets the TEST
# watch settings: this script only ever runs for the dev-flavour TEST build.
names = proj.build_configurations.map(&:name)
names.each do |n|
  watch.add_build_configuration(n, n.start_with?('Debug') ? :debug : :release) unless watch.build_configurations.any? { |c| c.name == n }
end
watch.build_configurations.each do |c|
  c.base_configuration_reference = xcconfig
  s = c.build_settings
  s['PRODUCT_BUNDLE_IDENTIFIER'] = BUNDLE
  s['WK_COMPANION_BUNDLE_ID'] = COMPANION
  s['INFOPLIST_FILE'] = 'AlrtWatch/Info.plist'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['ASSETCATALOG_COMPILER_APPICON_NAME'] = 'AppIcon'
  s['DEVELOPMENT_TEAM'] = 'JR89M7CYPR'
  s['SWIFT_VERSION'] = '5.0'
  s['SDKROOT'] = 'watchos'
  s['SUPPORTED_PLATFORMS'] = 'watchos watchsimulator'
  s['TARGETED_DEVICE_FAMILY'] = '4'
  s['WATCHOS_DEPLOYMENT_TARGET'] = '9.0'
  s['SKIP_INSTALL'] = 'YES'
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['CODE_SIGN_STYLE'] = 'Manual'
  s['CODE_SIGN_IDENTITY'] = 'Apple Distribution'
  s['PROVISIONING_PROFILE_SPECIFIER'] = profile
end

# Embed the watch app in the iPhone app (Watch/ inside the .app).
runner.add_dependency(watch)
phase = runner.new_copy_files_build_phase('Embed Watch Content')
phase.dst_subfolder_spec = '16'
phase.dst_path = '$(CONTENTS_FOLDER_PATH)/Watch'
bf = phase.add_file_reference(watch.product_reference, true)
bf.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }

# Place it right after "Embed Foundation Extensions" (before Thin Binary and
# the CocoaPods phases); appended at the end it makes a build cycle.
runner.build_phases.delete(phase)
anchor = runner.build_phases.index { |p| p.display_name == 'Embed Foundation Extensions' } ||
         runner.build_phases.index { |p| p.display_name == 'Embed Frameworks' }
abort('No embed phase to anchor the watch phase on') unless anchor
runner.build_phases.insert(anchor + 1, phase)
puts "Build phases: #{runner.build_phases.map(&:display_name).join(' > ')}"

proj.save

# Make sure the dev scheme builds the watch target too (it is a dependency of
# Runner, so archiving the scheme pulls it in).
puts "Attached and embedded AlrtWatch (#{BUNDLE}) with profile #{profile}."
