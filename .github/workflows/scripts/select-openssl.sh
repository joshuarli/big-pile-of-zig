#!/bin/sh
set -eu

prefix=$(brew --prefix openssl)
test -x "$prefix/bin/openssl"
printf '%s\n' "$prefix/bin" >> "${GITHUB_PATH:?}"
