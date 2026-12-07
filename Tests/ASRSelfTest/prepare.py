"""Writes the ASR self-test Xcode project: a host app with the real AI-subtitle sources (MPVKit FFmpeg + sherpa-onnx)
and a unit-test bundle that drives them. Usage: prepare.py <repo> <target dir>."""
from pathlib import Path
import sys

repo = Path(sys.argv[1]).resolve()
target = Path(sys.argv[2]).resolve()
here = Path(__file__).resolve().parent
(target / 'Host').mkdir(parents=True, exist_ok=True)
(target / 'Tests').mkdir(parents=True, exist_ok=True)
for name in ['CachedAudioSideReader.swift', 'PlaybackReadTrace.swift', 'PlaybackASRProbe.swift', 'SherpaSpeechEngine.swift', 'SpeechModelCatalog.swift', 'SpeechModelStore.swift', 'PlaybackASRTranscript.swift', 'AISubtitleTranslator.swift', 'AISubtitleTranslationSettings.swift', 'JapaneseReading.swift', 'DeepSeekSpeechRecognizer.swift']:
    (target / 'Host' / name).write_text((repo / 'Sources/Subtitles' / name).read_text())
(target / 'Host' / 'KeychainStore.swift').write_text((repo / 'Sources/Core/KeychainStore.swift').read_text())
for name in ['Stubs.swift', 'Host.swift']:
    (target / 'Host' / name).write_text((here / name).read_text())
(target / 'Tests' / 'ASRSelfTests.swift').write_text((here / 'ASRSelfTests.swift').read_text())
mpvkit = next(line.split('exactVersion:')[1].strip() for line in (repo / 'project.yml').read_text().splitlines() if 'exactVersion:' in line)
(target / 'project.yml').write_text(f'''name: ASRSelfTest
options:
  deploymentTarget:
    iOS: "15.0"
packages:
  MPVKit:
    url: https://github.com/mpvkit/MPVKit.git
    exactVersion: {mpvkit}
  SherpaOnnxKit:
    path: {repo / 'Packages/SherpaOnnxKit'}
targets:
  ASRHost:
    type: application
    platform: iOS
    sources: [Host]
    dependencies:
      - package: MPVKit
        product: MPVKit
      - package: SherpaOnnxKit
        product: SherpaOnnxKit
    settings:
      base:
        GENERATE_INFOPLIST_FILE: YES
        PRODUCT_BUNDLE_IDENTIFIER: com.oneplayer.asr-selftest-host
        SWIFT_VERSION: "5.0"
        ENABLE_TESTABILITY: YES
  ASRSelfTest:
    type: bundle.unit-test
    platform: iOS
    sources: [Tests]
    dependencies:
      - target: ASRHost
    settings:
      base:
        GENERATE_INFOPLIST_FILE: YES
        PRODUCT_BUNDLE_IDENTIFIER: com.oneplayer.asr-selftest
        SWIFT_VERSION: "5.0"
        TEST_HOST: "$(BUILT_PRODUCTS_DIR)/ASRHost.app/ASRHost"
        BUNDLE_LOADER: "$(TEST_HOST)"
schemes:
  ASRSelfTest:
    build:
      targets:
        ASRSelfTest: [test]
    test:
      targets: [ASRSelfTest]
''')
