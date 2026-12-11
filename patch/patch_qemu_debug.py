#!/usr/bin/env python3
"""Mirror QEMU stderr + argv into Documents/qemu-debug.log on iOS."""
import pathlib
import sys

p = pathlib.Path(sys.argv[1])
s = p.read_text(encoding="utf-8")

if "#import <Foundation/Foundation.h>" not in s:
    s = s.replace("#import <TargetConditionals.h>",
                  "#import <TargetConditionals.h>\n#import <Foundation/Foundation.h>", 1)

anchor = """    UTMQemuSystem *self = (UTMQemuSystem *)process;
    int ret = self->_qemu_init(argc, argv, envp);"""
insert = """    UTMQemuSystem *self = (UTMQemuSystem *)process;
#if TARGET_OS_IPHONE
    // Keep a copy of QEMU's own diagnostics where the user can read it from
    // the Files app. UTM only surfaces a generic "Internal error" for -1.
    NSArray *docPaths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *debugPath = [docPaths.firstObject stringByAppendingPathComponent:@"qemu-debug.log"];
    freopen([debugPath fileSystemRepresentation], "a+", stderr);
    fprintf(stderr, "\\n=== QEMU argv (argc=%d) ===\\n", argc);
    for (int i = 0; i < argc; i++) {
        fprintf(stderr, "[%d] %s\\n", i, argv[i]);
    }
    fprintf(stderr, "=== end argv ===\\n");
    fflush(stderr);
#endif
    int ret = self->_qemu_init(argc, argv, envp);"""

if anchor not in s:
    sys.exit("FATAL: startQemu anchor missing")
s = s.replace(anchor, insert, 1)
p.write_text(s, encoding="utf-8")
print("patched QEMU stderr mirror -> Documents/qemu-debug.log")
