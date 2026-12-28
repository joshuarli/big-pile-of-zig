# BPOZ-335: POSIX regex evidence

Evidence-only branch. Do not merge these QA controllers as product tooling.
The production issue remains open. This branch neither changes a vendor
file nor blesses a new reference release.

## Landed leftmost correction

BPOZ PR #208 landed as e5cf0eae5a22092e9033cd3f337409a6ecf9b39c.
Its resulting tree c30facd4c0c175482428a6fc3841842d036e9441 exactly equals
the tested PR merge tree at 53ba53d81dce6928106b687bfa36e7bb1f92ee4d.
Hosted run 52217666884 passed all 22 jobs. Combined artifact 18018634655
contains all nine amd64 and ten arm64 sharded reports, with SHA-256
ea617725b0674a4726e7f4b05ce57e4bfdd9e534983ea4a21aa67f5c9f9242b6.
The replay was native Linux musl with Zig 0.17.1, not a native macOS
qualification. The subsequent counted and anchor studies below are separate.

## Counted repetitions

Baseline: XSH c24530c4f2bbe2c131d0781e62c6f99f70516387, using the same
nine source blobs as the BPOZ donor under `libs/posix-regex/vendor/musl-regex`.
The baseline already has the separate leftmost correction.

| Run | XSH source commit | regcomp.c Git blob | regcomp.c SHA-256 |
| --- | --- | --- | --- |
| Baseline | c24530c4f2bbe2c131d0781e62c6f99f70516387 | fb24556ebe12e33cd07d86a7953e2ce30f45c3b7 | 56b0a765e084a5cd3ed7113a893b50d259265ba76b6bea98889c45d7aec302a0 |
| Rejected v1 | d22ba0bc3343bec38c1b9373fe9b4e5417f0c213 | 713b52cf30a77747bb1a5ee1c7b24bdfa452849b | a44fd223fbfe9f6c0fd328e09bd83a3ff97b46999357e041e961f02d9efe7f92 |
| Staged v2 | 3823a6c6940495ba00265ba901d395484b787a39 | 238ff581801f756f17a74ddcfd94a9d4d25a2ac6 | 86618fe6537ce784abe9d3be9fbcbf32c874cfb1f63385ee1424575dcf664de1 |

v1 retained nested position offsets, but a zero-count repeat leaves
holes in the original span, not surviving leaves. It therefore newly
accepted `aacd` for `((a{2}b{0})?c){2}d`. The pattern requires two
`c`s. Keep v1's seven new disagreements as a negative control. v2
advances each copy by its surviving position span, retaining shared
class positions, and reserves a distinct dummy-final position.

The retained v2 probe fixes 238 of 247 baseline disagreements in 22,594
bounded comparisons with GNU libc 2.41, and adds none. The nine remaining
differences are five nullable-anchor rows, one old repeated-group
subcapture difference, and three intentionally different parser
diagnostic codes. This is not full POSIX parity.

The four XSH integration witnesses in v2's
`tests/xsh/stdlib/regex-counted-repetitions.xsh` passed check and lint
with packaged XSH `35e375a971999a07faafd7267932d69277ee4d91`. They all
failed when run with that unpatched product, with the expected spans or
unexpected match. The repaired witnesses were verified in the compiled C
donor probe only. No full XSH product, renewed reference or BPOZ product
claim follows from this evidence.

## Nullable anchors

`anchor-oracle.py` independently executes a bounded grammar using
memoized endpoint reachability, not a copy of the vendor matcher. In
15,488 whole-match rows the model and glibc agree on 14,931, of which the
current donor differs on 5,135. Keep the 557 model/GNU disagreements
outside promotion: they largely concern newlines with REG_NEWLINE off,
plus a small combined NOSUB case. This bounded model does not judge
subcapture ordering, backreferences or syntax outside these generated
patterns; the separate capture table intentionally preserves conflicting
GNU observations.

Required checks include `(^)?a` matching `ba` at [1,2) with the
unsatisfied subgroup absent, and matching `a` at [0,1) with the
satisfied subgroup at [0,0). Preserve rejection for mandatory
`a(^)+`. Also cover the initial and final TNFA transitions,
concatenated and alternative empty paths, REG_NEWLINE/NOTBOL/NOTEOL,
and the no-subcapture execution route. A patch that merely deletes the
anchor or blindly substitutes an empty path is incorrect.

The source cause is the compiler's unconditional selection of one
statically nullable path: it collects that path's tags and anchor
assertions before knowing the actual search context. One repair to
prototype is a bounded context partition, keeping the existing
preference order among feasible empty paths. For each input boundary,
the existing BOL/EOL, previous/current word and outer-boundary facts
fit a five-bit index. An empty path can carry a 32-bit context mask;
concatenation intersects masks and a nullable union selects its
preferred child only in covered contexts. Preserve distinct firstpos
alternatives when their masks/tags differ; position-only transition
deduplication would otherwise discard the new branches. Retain the
ordinary unguarded path and test both parallel and backtracking
execution without changing word-boundary semantics. This is a design
hypothesis, not an existing implementation or performance claim.

## Reproduce the isolated probes

Use an existing XSH checkout with the three named commits fetched,
the repository's verified Zig 0.17.1 Linux x86-64 musl payload, and
an x86-64 Linux host with GNU libc 2.41 for the independent oracle. Do
not install separate production tools for these controllers. The Zig
payload's verified tree digest is
aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051.
Set `XSH_REPO` to the checkout and `ZIG` to the absolute path of
the verified launcher; preserve its normal environment. Run from this
evidence directory.

```sh
set -eu
export LC_ALL=C
dir=$(pwd)
work=$(mktemp -d)
for name in base candidate candidate-v2; do
  case $name in
    base) rev=c24530c4f2bbe2c131d0781e62c6f99f70516387 ;;
    candidate) rev=d22ba0bc3343bec38c1b9373fe9b4e5417f0c213 ;;
    candidate-v2) rev=3823a6c6940495ba00265ba901d395484b787a39 ;;
  esac
  src=$work/$name
  mkdir "$src"
  while read -r _ sum file; do
    git -C "$XSH_REPO" show "$rev:third_party/musl-regex/$file" > "$src/$file"
    if [ "$name" = base ] || [ "$file" != regcomp.c ]; then
      printf '%s  %s\n' "$sum" "$src/$file" | sha256sum -c -
    fi
  done < source-basis.txt
  case $name in
    candidate) sum=a44fd223fbfe9f6c0fd328e09bd83a3ff97b46999357e041e961f02d9efe7f92 ;;
    candidate-v2) sum=86618fe6537ce784abe9d3be9fbcbf32c874cfb1f63385ee1424575dcf664de1 ;;
  esac
  if [ "$name" != base ]; then
    printf '%s  %s\n' "$sum" "$src/regcomp.c" | sha256sum -c -
  fi
  "$ZIG" cc -target x86_64-linux-musl -static -std=c11 -Os \
    -fno-builtin -fno-unroll-loops -fPIC -I"$src" -include "$src/shim.h" \
    "$src/regcomp.c" "$src/regexec.c" "$src/regerror.c" \
    "$src/tre-mem.c" "$src/locale.c" "$dir/probe.c" -o "$work/$name-probe"
done
ln -s "$dir/differential.py" "$work/differential.py"
mkdir "$work/v2"
ln -s "$work/base-probe" "$work/v2/base-probe"
ln -s "$work/candidate-v2-probe" "$work/v2/candidate-probe"
ln -s "$dir/differential.py" "$work/v2/differential.py"
python3 -I differential.py "$work/v2" > "$work/v2-initial.txt"
python3 -I constructive.py "$work" > "$work/v1-constructive.txt"
python3 -I constructive.py "$work/v2" > "$work/v2-constructive.txt"
python3 -I anchor-oracle.py "$work" > "$work/anchor-oracle.txt"
python3 -I anchor-captures.py "$work" > "$work/anchor-captures.txt"
for f in v2-initial v1-constructive v2-constructive anchor-oracle anchor-captures; do
  diff -u "receipts/$f.txt" "$work/$f.txt"
done
```

Observed original probe SHA-256 values: baseline
b1e0426a53fd524862380a76619f43b462e2d4fa475e96885b6e923d020482f5;
v1 b06c2bedf9af34bf6b13d11112b7b1484e5b802090cb490c2fab05999fc40319;
v2 d7bb86a32b7b7c2c449274c01b389fb9380e106d20f2041f668efa4c1dff897d.
The outputs, witness inputs, and source hashes above are the intended
evidence; new compiler or host versions are not silently substituted.
