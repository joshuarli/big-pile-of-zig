# Rejected anchor prototype: capture participation

This preserved experiment fixes whole-match recognition, not complete regex
semantics. Do not apply it as a donor update. It depends on the exact staged
counted candidate 3823a6c6940495ba00265ba901d395484b787a39.

Apply `guarded-nullable-rejected.patch` only to a temporary copy of
that source if replaying. Build the same static test probe and source
basis described one directory up; the patch changes only
`regcomp.c`, `regexec.c`, and `tre.h`. The actual source SHA-256
values after applying the patch were:

```text
0021325f738b10da2479a078e2c407145f655d78b6d720a17a2c8cc9d6c8b5c8  regcomp.c
0056d91abc2c9851cfa143ae688525e86b51b14debb715fd913e1d2ec909f30e  regexec.c
7759df3b523d0281b2aba3691142ef591859f8caa79f301dff27dc0cb05ae441  tre.h
3f74ae0ceff50d4a04d8cd111109a18c2f80d522ff7709def2999641b4135f01  anchor probe
```

The static prototype matched the independent whole-span model on all
15,488 cases; the baseline mismatched on 5,495, or 5,135 restricted to
the 14,931 rows whose GNU result agrees with the independent model.
The 557 GNU/model disagreements are not counted as GNU parity. All
five previously failing anchor rows in the 24-row directed whole-span
corpus also match GNU now; the counted suite retained its previous result.

It is still rejected. For example, `(^)?a` on `ba` has whole
span [1,2) and a nonparticipating first submatch. The prototype
incorrectly returns an empty participating submatch [1,1). Likewise
a skipped end assertion can leave a false-empty capture. On the
positive control `(^)?a` on `a` the actual [0,0) submatch is right,
and mandatory `a(^)+` still rejects. The test must distinguish all three.

The new 32-context partition selects a viable nullable path, but
`tre_add_tags()` has already flushed both capture endpoints after
the optional assertion at the next consuming literal, so the skipped
path shares tags with the participating path. Making assertion leaves
own pending start tags is a narrower next experiment than changing
capture policy. Do not accept it without checking nested repetitions,
earlier-iteration tags, backreferences and the old feasible/null
capture behavior. The two observed empty-capture backreference problems
remain baseline problems; the recorded probe did not fix them.

## Raw output conventions

- `whole-span.txt`: run the parent directory's `anchor-oracle.py`
  with the prototype as `base-probe` and the parent directory's
  `differential.py` in the temporary probe directory.
- `counted-controls.txt` and `constructive.txt`: run the parent's
  corresponding controllers using counted v2 as `base-probe` and the
  prototype as `candidate-probe`.
- `capture-controls.txt`: run the parent directory's
  `anchor-captures.py` with the prototype as `base-probe` and
  counted v2 as `candidate-v2-probe`. Output order per row is the
  pattern/args, prototype, counted v2, then GNU libc 2.41.
- The separate bounded mask-algebra sanity model checked 3,000 ASTs
  over 32 contexts each (96,000 total), seeing at most four selected
  variants. On the first 9,600 checks, dropped-guard, reversed-choice
  and missing-skip mutants failed 1,560, 556 and 912 cases. This
  supports the context partition, not the donor's capture semantics.
