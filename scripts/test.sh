#!/bin/sh
# Command Line Tools ship Swift Testing outside the default search path.
set -e
cd "$(dirname "$0")/.."
tools=/Library/Developer/CommandLineTools/Library/Developer
exec nice swift test -j 2 --disable-xctest \
  -Xswiftc -F -Xswiftc "$tools/Frameworks" -Xlinker -F -Xlinker "$tools/Frameworks" \
  -Xlinker -rpath -Xlinker "$tools/Frameworks" -Xlinker -rpath -Xlinker "$tools/usr/lib" "$@"
