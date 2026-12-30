# Create a disposable, native-only device project with the CocoaPods xcodeproj gem.
require 'xcodeproj'
project = Xcodeproj::Project.new('VideoApp.xcodeproj')
target = project.new_target(:application, 'VideoApp', :ios, '16.0')
target.add_system_frameworks(%w[AVFoundation CoreMedia CoreVideo Metal UIKit])
target.add_file_references([project.new_file(File.join(__dir__, 'main.mm'))])
resources = %w[video.metal reel.mp4].map { |file| project.new_file(file) }
resources.first.explicit_file_type = 'text'
target.add_resources(resources)
target.build_configurations.each do |config|
  config.build_settings.update(
    'CLANG_ENABLE_OBJC_ARC' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'PRODUCT_BUNDLE_IDENTIFIER' => 'org.hyperblur.hbVideo',
    'TARGETED_DEVICE_FAMILY' => '1',
    'INFOPLIST_FILE' => 'Info.plist',
    'CODE_SIGN_STYLE' => 'Automatic'
  )
end
project.save
