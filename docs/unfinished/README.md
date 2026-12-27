# Unfinished patches

Kept so that they aren't lost. Neither applies to `main`.

- `smaller-expressions.patch` applies to `7503d59b4`. It makes the parser's expression nodes smaller, from 248 to about 88 bytes, to save part of the 48 MB they took for Repomod uncached. It compiles. After its last correction the output wasn't compared again, the suite wasn't run and the gain wasn't measured.
- `verifier-mutation-tool.patch` was made on a private commit that later landed on `main` in another form, so expect to place it by hand. It adds `zxsh --audit`, which changes prepared programs at random and records each crash of the verifier. It is a scratch tool, not product code.

## `ending-scripts/`

One-off comparisons of ZXSH with pinned Rust XSH (`6aa5a740`). Some found a wrong exit 0 that the kept scripts of `zxsh-endings` had missed. The paths at the top of each file belong to machines that are gone, so change them first.

- `rel3.py SEED COUNT JOBS OUT RUST ZXSH`: random nested blocks without a signal. `see.py` shows what differs.
- `pipes.py`, `pipes2.py`, with `kill.py`, `cmpb.py` and `cls.py`: what commands do after a stop.
- `jobs.py`, `cmp.py`: what a parallel job still does after another one failed. `sig2.py`: a signal inside a comprehension.
- `nm.py`, `jx.py`, `jr.py`, `jy.py`, `jz.py`, with `ign.py` and `look.py`: exits, second signals and nested parallel maps.
- `default-arguments.py`: failing default arguments. `nest.py`: more scripts for `kill.py`.
- `words.py`: `??` and `?` in commands. `eqs.py`: comparing, printing and converting values.
- `chance.py RUNS JOBS [ID]`: parity cases many times under load.
- `earlier-job-fault.xsh`: the wrong exit 0 that #169 fixed.
