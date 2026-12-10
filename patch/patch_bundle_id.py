#!/usr/bin/env python3
"""Point the iOS-SE target at the standalone Windows bundle identifier."""
import pathlib
import sys

OLD = '$(PRODUCT_BUNDLE_PREFIX:default=com.utmapp).UTM-SE'
NEW = 'com.windows.arm'

p = pathlib.Path(sys.argv[1])
s = p.read_text(encoding='utf-8')
count = s.count(OLD)
if count == 0:
    sys.exit('FATAL: iOS-SE bundle id anchor not found')
p.write_text(s.replace(OLD, NEW), encoding='utf-8')
print(f'patched {count} bundle id references -> {NEW}')
