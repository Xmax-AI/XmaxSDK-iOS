Pod::Spec.new do |spec|
  spec.name = 'XmaxSDK-VeRTC'
  spec.version = '2.2.0'
  spec.summary = 'Volcengine RTC transport for XmaxSDK on iOS.'
  spec.homepage = 'https://xmax.ai'
  spec.license = { type: 'MIT', file: 'LICENSE' }
  spec.author = { 'XMAX.AI PTE. LTD.' => 'sdk@xmax.ai' }
  spec.source = {
    git: 'https://github.com/Xmax-AI/XmaxSDK-iOS.git',
    tag: spec.version.to_s
  }

  spec.platform = :ios, '15.0'
  spec.swift_version = '6.0'
  spec.module_name = 'XmaxSDK_VeRTC'
  spec.static_framework = true
  spec.source_files = 'Sources/XmaxSDK-VeRTC/**/*.swift'
  spec.dependency 'XmaxSDK', spec.version.to_s
  spec.dependency 'VolcEngineRTC/Core', '3.60.108.600'
  spec.dependency 'VolcEngineRTC/RealXBase', '3.60.108.600'
  spec.dependency 'VolcEngineRTC/RTCFFmpeg', '3.60.108.600'
end
