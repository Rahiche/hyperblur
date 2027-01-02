Pod::Spec.new do |s|
  s.name = 'hyperblur_metal'
  s.version = '0.1.0'
  s.summary = 'Full-resolution Metal texture blur for Flutter.'
  s.homepage = 'https://github.com/Rahiche/hyperblur'
  s.license = { :file => '../LICENSE' }
  s.author = 'HyperBlur contributors'
  s.source = { :path => '.' }
  s.source_files = 'hyperblur_metal/Sources/hyperblur_metal/*.swift'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.frameworks = 'Metal', 'CoreVideo', 'MetalPerformanceShaders', 'CoreImage'
  s.swift_version = '5.0'
end
