Pod::Spec.new do |s|
  s.name = 'hyperblur'
  s.version = '0.4.0'
  s.summary = 'Native video textures for HyperBlur'
  s.homepage = 'https://github.com/Rahiche/hyperblur'
  s.license = { :file => '../LICENSE' }
  s.author = 'HyperBlur contributors'
  s.source = { :path => '.' }
  s.source_files = 'hyperblur/Sources/hyperblur/**/*.{h,mm}'
  s.public_header_files = 'hyperblur/Sources/hyperblur/include/hyperblur/*.h'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'
  s.frameworks = 'AVFoundation', 'VideoToolbox', 'Metal', 'CoreVideo', 'CoreMedia'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17' }
end
