# BPOZ-11: comparator admission controls

Source-only comparator correction
751d4f0974fe88f623b8b781bed7c2802b67f9f9 is a separate child of timing correction
d4e0a621d99e19b94c4fc7f73848fb3d300749f9, both based on main
7abd9d1b394a548e29559d563f3f44bd406c757c. No crypto-provider source changed.
Final source branch head dba13f4851c23d24292b30a2e8bd4bfd76f9c989 has identical
comparator and test code; shell-only follow-up uses Python -B to avoid dirtying
checkout with bytecode caches (exact shell syntax check exit0; SHA256
3b696010fb56a008fae78ead54c9db23a394ae61c7f1ec78ea47345ceb1ab698).
The historical 3,611-row report is NOT validated independent agreement:
both real drivers emit `index result`, but the old comparator compared only
the index and a nonexistent third field.

Exact staged scripts were fetched by commit and local Git blob hash checked.
Python 3.12.16 on Linux x86-64 executed
`python3 tools/qualification/test_compare.py -v`: 5 tests, 0.004s, exit0;
includes 22 negative subcases and two positive cases and malformed/truncated/reordered
or duplicate output controls, exact vector skip dispositions and real-value
mismatches. `sh -n tools/qualification/run.sh` exit0.

Independent CLI witness used the following one-row files:

```text
input:  op one
native: 1 accept
oracle: 1 reject
```

- Old comparator against the different values: exit0, reported agree=1.
- Fixed comparator against the same different values: exit1, agree=0,
  disagree=1, case1 explicitly diagnosed.
- Fixed comparator against identical native output: exit0, agree=1.

Source SHA256:
- old compare.py 40b2766db5d6b2fc3dca75808e8549e3db29fb42329d57b83d31789ebb05f0f5
- fixed compare.py ec2726a84e5909e215bd8806651b3949fdbf22a7ec404fb71d7353e7202ef4f1
- test_compare.py ed297c11852bf3271e74e677d0cc4b9f7b8887717569be954a5c0fd0f219456a
- run.sh 77fe5d7610997c12c69dde87620436430eab95a25b3f1ddf464976d46cd3f980

Raw logs SHA256: controls e66d8d0cc40da00d5546caad43ee7ff98c357b8d2dfb1f9bff097fe08f97d072,
old mismatch 5ae5339a7b0a27ef1c3e3f780453495781f9ce0e1c665359b946e222c9f91e09,
new mismatch 8bc892f31d681526ab50b0c6db8bd4f3be5e0b169d30b4eb81dd6d77c52172b8,
new positive 5ae5339a7b0a27ef1c3e3f780453495781f9ce0e1c665359b946e222c9f91e09.

No native provider, Rust oracle or timing execution took place here. See
[the hosted recipe](native-primitive-hosted-recipe.md) for the mandatory
exact-current two-architecture rerun. Historical vector counts still need
current qualification; previous differential agreement is explicitly
retracted. No production approval or independent security review.
