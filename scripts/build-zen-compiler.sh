#!/bin/bash
# Build the v3 compiler for this host from a Zen checkout without modifying it.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
source_dir="$(cd "${1:?usage: build-zen-compiler.sh ZEN_V3_CHECKOUT}" && pwd)"
destination="$repo/.build/zen-toolchain"
mkdir -p "$destination"
stage="$(mktemp -d "$destination/stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
runtime="$repo/Packages/ZenSyntax/Vendor/tree-sitter/lib"
cp -R "$source_dir/src" "$source_dir/std" "$source_dir/Makefile" "$stage/"
cc -O2 -I"$runtime/include" -I"$runtime/src" -c "$runtime/src/lib.c" -o "$stage/tree-sitter.o"
make -C "$stage" -j2 build/zen-compiler CXXFLAGS="-O2 -Wall -Wextra -include unistd.h" TREE_SITTER_CFLAGS="-I$runtime/include" TREE_SITTER_LIBS="$stage/tree-sitter.o"
mv "$stage/build/zen-compiler" "$destination/zen-compiler"
