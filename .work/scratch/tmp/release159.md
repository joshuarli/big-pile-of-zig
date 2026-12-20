Opt-in Linux x86-64-v3 musl build requiring AES, PCLMUL and ADX. Keep Rust XSH as the production default. Use a disposable copy of the workload and explicit executable paths.

- ZXSH source `9a0a858d627011bbd96df8a595be11d6c3b16256`
- XSH reference `6aa5a740ab1fb218bad6ec161c96edbfda9d99c8`
- Archive SHA-256 `e54ab6e30cd6728a25a1240bffc2e972920a230452869c92878e18985f7a2fbe`

The unsigned archive contains three static ReleaseSafe executables with native test overrides disabled. The manifest records the toolchain, build settings and member digests. Verify the digest and source revisions using the [unpack procedure](https://github.com/joshuarli/big-pile-of-zig/blob/9a0a858d627011bbd96df8a595be11d6c3b16256/docs/zxsh-experimental.md).

```sh
gh release download zxsh-experimental-9a0a858d627011bbd96df8a595be11d6c3b16256 --repo joshuarli/big-pile-of-zig --pattern 'zxsh-experimental-9a0a858d627011bbd96df8a595be11d6c3b16256-x86_64-linux-musl.tar.gz'
python3 -I scripts/zxsh-experimental.py unpack 'zxsh-experimental-9a0a858d627011bbd96df8a595be11d6c3b16256-x86_64-linux-musl.tar.gz' ./zxsh-trial \
  --sha256 e54ab6e30cd6728a25a1240bffc2e972920a230452869c92878e18985f7a2fbe \
  --revision 9a0a858d627011bbd96df8a595be11d6c3b16256 \
  --xsh 6aa5a740ab1fb218bad6ec161c96edbfda9d99c8
```

The unpacked tools passed 1,396 pinned Repomod cases and unchanged Buildlib (382 passes, 30 skips and ten XSH behavior files). Separate Linux verification builds matched 15,288 native passes and 337 skips with no differences or lost protected IDs. **2,204 native outcomes remain unsupported.** The script sweep had no divergences, 168 unsupported files and seven unmeasured files. One paired case requires Darwin. Experimental use only.
