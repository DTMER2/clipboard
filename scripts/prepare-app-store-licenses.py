#!/usr/bin/env python3
"""Collect notices from the resolved native translation dependencies."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
checkouts = root / 'work/SourcePackages/checkouts'
paths = []
for package in sorted(checkouts.iterdir()):
    for name in ('LICENSE', 'LICENSE.txt', 'LICENSE.md', 'NOTICE', 'NOTICE.txt'):
        candidate = package / name
        if candidate.is_file():
            paths.append(candidate)
for relative in (
    'mlx-swift/Source/Cmlx/mlx/LICENSE',
    'mlx-swift/Source/Cmlx/mlx-c/LICENSE',
    'mlx-swift/Source/Cmlx/metal-cpp/LICENSE.txt',
    'mlx-swift/Source/Cmlx/json/LICENSE.MIT',
    'mlx-swift/Source/Cmlx/fmt/LICENSE',
):
    candidate = checkouts / relative
    if not candidate.is_file():
        raise SystemExit(f'Missing dependency notice: {relative}')
    paths.append(candidate)
if not paths:
    raise SystemExit('Resolve the Xcode packages before collecting licenses.')
sections = ['MacClipboard — Third-party software notices\n\nModel weights are not bundled. Their respective licenses apply separately.']
for path in paths:
    sections.append(f'{path.relative_to(checkouts)}\n\n{path.read_text()}')
# The PLaMo 3 runtime is ported from the model's bundled code, which is adapted from mlx-lm.
additional = root / 'XcodeSupport/AppStore/AdditionalNotices'
for title, name in (
    ('PLaMo 3 runtime — Built with PLaMo. PLaMo Community License Agreement',
     'PLaMo-Community-License-en.txt'),
    ('PLaMo Community License Agreement (Japanese)', 'PLaMo-Community-License-ja.txt'),
    ('mlx-lm (portions of the PLaMo 3 model code)', 'mlx-lm-LICENSE.txt'),
):
    sections.append(f'{title}\n\n{(additional / name).read_text()}')
destination = root / 'XcodeSupport/AppStore/ThirdPartyNotices.txt'
destination.write_text('\n\n' + ('\n\n' + '=' * 72 + '\n\n').join(sections) + '\n')
print(f'Collected {len(paths)} dependency notices.')
