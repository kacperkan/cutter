#!/bin/sh
# Test runner. With the Xcode toolchain active (xcode-select -p →
# /Applications/Xcode.app/...), plain `swift test` works — swift-testing's
# framework and lib_TestingInterop.dylib are on the default search path.
#
# If you ever revert to the bare Command Line Tools toolchain, this wrapper's
# git history has the extra -F/-rpath flags that were needed there.
exec swift test "$@"
