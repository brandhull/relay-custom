#!/bin/sh
# Usage: Tools/EmersonWriterCheck/run.sh <throwaway notes folder with "test" in its name>
set -e
here=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d)
swiftc -O -o "$out/check" "$here/../../App/Sources/App/EmersonNoteWriter.swift" "$here/main.swift"
"$out/check" "$1"
