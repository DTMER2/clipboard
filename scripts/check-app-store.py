#!/usr/bin/env python3
"""Check a local App Store candidate; this does not submit or approve an app."""
import argparse
import json
import plistlib
import subprocess
from pathlib import Path
from urllib.parse import urlsplit


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('app', type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    failures = []
    if not args.app.is_dir():
        parser.error('App bundle does not exist')

    bundles = [args.app, *args.app.glob('Contents/PlugIns/*.appex'),
               *args.app.glob('Contents/XPCServices/*.xpc')]
    for bundle in bundles:
        verification = subprocess.run(['codesign', '--verify', '--strict', str(bundle)],
                                      capture_output=True)
        if verification.returncode:
            failures.append(f'{bundle.name}: signature verification failed')
        result = subprocess.run(['codesign', '-d', '--entitlements', '-', '--xml', str(bundle)],
                                capture_output=True)
        try:
            entitlements = plistlib.loads(result.stdout) if result.returncode == 0 else {}
        except plistlib.InvalidFileException:
            entitlements = {}
        if entitlements.get('com.apple.security.app-sandbox') is not True:
            failures.append(f'{bundle.name}: App Sandbox is not enabled in the signature')
        if not (bundle / 'Contents/Resources/PrivacyInfo.xcprivacy').is_file():
            failures.append(f'{bundle.name}: privacy manifest is missing')

    info = plistlib.loads((args.app / 'Contents/Info.plist').read_bytes())
    expected_services = {'translateSelection', 'searchSelection'}
    services = {service.get('NSMessage') for service in info.get('NSServices', [])}
    if not expected_services.issubset(services):
        failures.append('Sandbox search/translation Services are not registered')
    resources = args.app / 'Contents/Resources'
    if not (resources / 'ThirdPartyNotices.txt').is_file():
        failures.append('Native translation dependency notices are missing')
    if not list(args.app.glob('Contents/**/mlx-swift_Cmlx.bundle/**/default.metallib')):
        failures.append('The native MLX Metal library is missing')
    if not info.get('NSHumanReadableCopyright', '').strip():
        failures.append('Copyright owner is not set')
    for bundle in bundles[1:]:
        child = plistlib.loads((bundle / 'Contents/Info.plist').read_bytes())
        for key in ['CFBundleShortVersionString', 'CFBundleVersion']:
            if child.get(key) != info.get(key):
                failures.append(f'{bundle.name}: {key} differs from the main app')

    metadata = json.loads((root / 'XcodeSupport/AppStore/submission.json').read_text())
    for key in ['support_url', 'support_email', 'privacy_policy_url', 'copyright_owner', 'feature_scope']:
        if not isinstance(metadata.get(key), str) or not metadata[key].strip():
            failures.append(f'Submission metadata is not decided: {key}')
    for key in ['support_url', 'privacy_policy_url']:
        value = metadata.get(key)
        if isinstance(value, str):
            url = urlsplit(value)
            if url.scheme not in ['https', 'http'] or not url.hostname:
                failures.append(f'Submission URL is invalid: {key}')
    if metadata.get('price') is None:
        failures.append('Price is not decided')
    for field, plist_key in [('version', 'CFBundleShortVersionString'), ('build', 'CFBundleVersion'),
                             ('bundle_id', 'CFBundleIdentifier'), ('category', 'LSApplicationCategoryType')]:
        if metadata.get(field) != info.get(plist_key):
            failures.append(f'Submission metadata differs from the app: {field}')
    for language, listing in metadata.get('localizations', {}).items():
        if len(listing.get('subtitle', '')) > 30 or len(listing.get('keywords', '')) > 100:
            failures.append(f'Listing length limit exceeded: {language}')
    if metadata.get('sandbox_runtime_verified') is not True:
        failures.append('Sandbox runtime acceptance checks are incomplete')
    if metadata.get('privacy_answers_reviewed') is not True:
        failures.append('App Privacy answers need review for the final feature scope')
    if metadata.get('screenshots_verified') is not True:
        failures.append('App Store screenshots have not been verified')
    if (args.app / 'Contents/Resources/local-llm-supervisor').exists():
        failures.append('External Python/MLX supervisor is still bundled; Store runtime design is unresolved')
    executable = args.app / 'Contents/MacOS' / info['CFBundleExecutable']
    symbols = subprocess.run(['nm', '-u', str(executable)], capture_output=True, text=True)
    if symbols.returncode:
        failures.append('Could not inspect executable imports')
    elif 'AXUIElementCreateApplication' in symbols.stdout:
        failures.append('Other-app Accessibility selection capture is still linked; Sandbox flow is unresolved')

    for failure in failures:
        print(f'BLOCKED: {failure}')
    if failures:
        print(f'{len(failures)} checks require attention; do not submit this candidate.')
        return 1
    print('Local candidate checks passed. App Store export, Apple validation, and App Review are separate requirements.')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
