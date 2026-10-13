#!/bin/zsh
# Runs `swift test`. With Xcode selected that is all there is to it. With only the Command Line Tools,
# Swift Testing lives outside the default search paths, so point the compiler and linker at it.
set -e
cd "$(dirname "$0")/.."
CLT=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
if [[ "$(xcode-select -p)" == /Library/Developer/CommandLineTools* && -d "$CLT/Testing.framework" ]]; then
    exec swift test -Xswiftc -F -Xswiftc "$CLT" -Xlinker -F -Xlinker "$CLT" -Xlinker -rpath -Xlinker "$CLT" "$@"
fi
exec swift test "$@"
