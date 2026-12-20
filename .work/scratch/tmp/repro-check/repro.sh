set -eu
asset=https://github.com/laputa-systems/xsh/releases/download/release-702157aa0d86d7d4a03cbfa89cd9f373fd450cc4/xsht-release-702157aa0d86d7d4a03cbfa89cd9f373fd450cc4-x86_64-linux-musl
curl -fL -o xsht "$asset"
echo '5812a0c576502ad809b95a975445c20251c9ca984b47d2a0a94c38ff569663f9  xsht' | sha256sum -c
chmod +x xsht
mkdir case
: > case/a.xsh
printf 'use z\nlet lint_y = 1\nprint $lint_y\n' > case/y.xsh
printf 'use y\nuse a\nlet lint_z = 1\nprint $lint_z\n' > case/z.xsh
cat > Dockerfile <<'EOF'
FROM scratch
COPY xsht /xsht
COPY case /case
ENTRYPOINT ["/xsht"]
EOF
docker build --no-cache -q -t xsh-lint-root-repro . >/dev/null
set +e
docker run --rm xsh-lint-root-repro lint /case >directory.out 2>&1
status=$?
set -e
cat directory.out
test "$status" -eq 2
grep -q 'parse.module-cycle' directory.out
