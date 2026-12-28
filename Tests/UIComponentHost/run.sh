#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"
assets="$repo/Tests/UIComponentHost"
results="$repo/ui-component-results"
mkdir -p "$results/screenshots"
host="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/flek-ui-host.XXXXXXXX")"
mkdir -p "$host/App" "$host/Tests"
cd "$host"

# Only the two known visual component files and the contiguous generic native
# modal block are copied. This project has no dependencies on FlekDeck targets,
# app group storage, guest runtime, modules, signing tools, or IPA contents.
python3 - "$repo" "$host" "$results" <<'PY'
import hashlib
import pathlib
import shutil
import sys

repo, host, results = map(pathlib.Path, sys.argv[1:])
allowed = [
    'LiveContainerSwiftUI/FlekDeck/Home/FlekAppCard.swift',
    'LiveContainerSwiftUI/FlekDeck/Design/FlekDeckTheme.swift',
]
manifest = []
for relative in allowed:
    source = repo / relative
    data = source.read_bytes()
    (host / 'App' / source.name).write_bytes(data)
    manifest.append(f'{hashlib.sha256(data).hexdigest()}  {relative}')
relative = 'LiveContainerSwiftUI/Utilities/ViewExtensions.swift'
full = (repo / relative).read_bytes()
text = full.decode('utf-8')
start = text.index('private final class LCOriginalModalWindowReference')
end = text.index('struct NavigationBarProgressModifier:', start)
block = text[start:end]
assert 'public struct DocModifier:' in block
assert 'public struct TextFieldAlertModifier:' in block
# This is an exact source slice, with only imports prepended for isolation.
data = ('import SwiftUI\nimport UIKit\nimport UniformTypeIdentifiers\n' + block).encode()
(host / 'App' / 'NativeDialogs.swift').write_bytes(data)
manifest.append(f'{hashlib.sha256(full).hexdigest()}  {relative} (complete production file)')
manifest.append(f'{hashlib.sha256(block.encode()).hexdigest()}  {relative} (exact modal block)')
manifest.append(f'{hashlib.sha256(data).hexdigest()}  NativeDialogs.swift (block + imports)')
for name, subdir in [('FixtureHost.swift', 'App'), ('FixtureUITests.swift', 'Tests')]:
    source = repo / 'Tests' / 'UIComponentHost' / name
    shutil.copyfile(source, host / subdir / name)
    manifest.append(f'{hashlib.sha256(source.read_bytes()).hexdigest()}  {name} (test fixture)')
(results / 'source-provenance.txt').write_text('\n'.join(manifest) + '\n')
PY

ruby -e 'require "xcodeproj"' || gem install xcodeproj -v 1.27.0 --user-install --no-document
ruby -rxcodeproj <<'RUBY'
p = Xcodeproj::Project.new('FlekUIHost.xcodeproj')
app = p.new_target(:application, 'FlekUIHost', :ios, '17.0')
tests = p.new_target(:ui_test_bundle, 'FlekUIHostUITests', :ios, '17.0')
appgroup = p.main_group.new_group('App', 'App')
testgroup = p.main_group.new_group('Tests', 'Tests')
app.add_file_references(Dir.glob('App/*.swift').sort.map { |f| appgroup.new_file(File.basename(f)) })
tests.add_file_references(Dir.glob('Tests/*.swift').sort.map { |f| testgroup.new_file(File.basename(f)) })
tests.add_dependency(app)
p.root_object.attributes['TargetAttributes'] ||= {}
p.root_object.attributes['TargetAttributes'][tests.uuid] = { 'TestTargetID' => app.uuid }
[app, tests].each do |target|
  target.build_configurations.each do |config|
    settings = config.build_settings
    settings['SWIFT_VERSION'] = '5.0'
    settings['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
    settings['TARGETED_DEVICE_FAMILY'] = '1'
    settings['GENERATE_INFOPLIST_FILE'] = 'YES'
    settings['PRODUCT_BUNDLE_IDENTIFIER'] = target == app ? 'dev.nightvibes33.flek.ui-fixture' : 'dev.nightvibes33.flek.ui-fixture.tests'
    if target == app
      settings['INFOPLIST_KEY_UIApplicationSceneManifest_Generation'] = 'YES'
      settings['INFOPLIST_KEY_UILaunchScreen_Generation'] = 'YES'
    else
      settings['TEST_TARGET_NAME'] = app.name
    end
  end
end
p.save
scheme = Xcodeproj::XCScheme.new
scheme.configure_with_targets(app, tests, launch_target: true)
scheme.save_as(p.path, app.name, true)
RUBY

xcodebuild -version | tee "$results/xcode-version.txt"
xcrun simctl list -j runtimes > "$results/runtimes.json"
xcrun simctl list -j devicetypes > "$results/device-types.json"
selection="$(python3 - "$results/runtimes.json" "$results/device-types.json" <<'PY'
import json, sys, re
runtimes = json.load(open(sys.argv[1]))['runtimes']
types = json.load(open(sys.argv[2]))['devicetypes']
candidates = [x for x in runtimes if x.get('isAvailable') and x['name'].startswith('iOS ') and
              int(x['version'].split('.')[0]) >= 26]
if not candidates:
    raise SystemExit('No compatible iOS 26+ simulator runtime is installed')
runtime = max(candidates, key=lambda x: tuple(map(int, re.findall(r'\d+', x['version']))))
phone = next((x for x in types if x['name'] == 'iPhone 16'), None)
if phone is None:
    raise SystemExit('No iPhone 16 simulator device type is installed')
print(runtime['identifier'], phone['identifier'])
PY
)"
read -r runtime device_type <<< "$selection"
printf 'Runtime: %s\nDevice type: %s\n' "$runtime" "$device_type" | tee "$results/device-selection.txt"
udid="$(xcrun simctl create "Flek UI Component Test" "$device_type" "$runtime")"
cleanup() {
    xcrun simctl shutdown "$udid" || true
    xcrun simctl delete "$udid" || true
}
trap cleanup EXIT
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b | tee "$results/boot.log"

set +e
xcodebuild test \
    -project FlekUIHost.xcodeproj -scheme FlekUIHost \
    -sdk iphonesimulator -destination "platform=iOS Simulator,id=$udid" \
    -configuration Debug -derivedDataPath "$host/DerivedData" \
    -parallel-testing-enabled NO \
    -maximum-test-execution-time-allowance 300 \
    -resultBundlePath "$results/component-tests.xcresult" \
    CODE_SIGNING_ALLOWED=NO \
    | tee "$results/xcodebuild.log"
test_status=${PIPESTATUS[0]}
set -e
xcrun simctl io "$udid" screenshot "$results/final-screen.png" || true
if [[ -d "$results/component-tests.xcresult" ]]; then
    xcrun xcresulttool export attachments \
        --path "$results/component-tests.xcresult" --output-path "$results/screenshots" \
        > "$results/attachment-export.log" 2>&1 || {
            cat "$results/attachment-export.log"
            echo "XCTest attachment export failed"
            exit 1
        }
    xcrun xcresulttool get test-results summary --path "$results/component-tests.xcresult" \
        > "$results/test-summary.json"
fi
if [[ "$test_status" -ne 0 ]]; then
    echo "Isolated component test failed (not evidence of whole-app regression)."
    exit "$test_status"
fi
python3 - "$results" <<'PY'
import pathlib, json, sys
results = pathlib.Path(sys.argv[1])
summary = json.loads((results / 'test-summary.json').read_text())
assert summary.get('passedTests') == 1, summary
assert summary.get('failedTests') == 0 and summary.get('skippedTests') == 0, summary
screenshots = [p for p in (results / 'screenshots').rglob('*') if p.suffix.lower() in ('.png','.jpeg','.jpg')]
print(f'{len(screenshots)} exported screenshot images; one passed component test.')
assert len(screenshots) >= 8, 'Missing required checkpoint screenshots'
PY
