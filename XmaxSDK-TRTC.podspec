Pod::Spec.new do |spec|
  spec.name = 'XmaxSDK-TRTC'
  spec.version = '2.2.0'
  spec.summary = 'Tencent RTC transport for XmaxSDK on iOS.'
  spec.homepage = 'https://xmax.ai'
  spec.license = { type: 'MIT', file: 'LICENSE' }
  spec.author = { 'XMAX.AI PTE. LTD.' => 'sdk@xmax.ai' }
  spec.source = {
    git: 'https://github.com/Xmax-AI/XmaxSDK-iOS.git',
    tag: spec.version.to_s
  }

  spec.platform = :ios, '15.0'
  spec.swift_version = '6.0'
  spec.module_name = 'XmaxSDK_TRTC'
  spec.static_framework = true
  spec.source_files = 'Sources/XmaxSDK-TRTC/**/*.swift'
  spec.pod_target_xcconfig = {
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS' => '$(inherited) TRTC'
  }
  spec.dependency 'XmaxSDK', spec.version.to_s
  spec.dependency 'TXLiteAVSDK_TRTC', '13.6.21648'
end
