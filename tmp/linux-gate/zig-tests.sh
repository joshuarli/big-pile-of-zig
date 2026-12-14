set -u
git config --global --add safe.directory '*'
cd "$W"
echo "== ./zig build test-unit -Dmodule=process"
./zig build test-unit -Dmodule=process; echo "exit=$?"
echo "== ./zig build --build-file apps/zxsh/build.zig test"
./zig build --build-file apps/zxsh/build.zig test; echo "exit=$?"
