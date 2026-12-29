# Dynamic Result boundary after RelPath qualification

Read-only independent analysis; no implementation change, no #226 mutation. Exact c693c4c1e1bf1c38e309a770c86b6f12ff379cc7 native x86-64 product `e1d281e0c86a1ffff482d92569e6f8a18a3e678b4eb6c1f35d335733d996f41c` from #52451231530 artifact 18116655938; exact pinned Rust b29303014216eda9e3ec3625f37d1b89d9003c34 executable SHA `f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc`. The five relevant source blobs are identical in c693 and ac04e996ef3663e6c3a6cbd4f7b2a828f9b085dc: checker 580f592a, eval daf6e69d, lower cfddda53, types 5bf3ed36, verify d6cbf9cf.

The unchanged upstream `tests/xsh/stdlib/rel_path.xsh::test_stream_and_dynamic_call_read_rel_paths_as_paths` expects stdout `x\ny/z\n2\n`; the stream and RelPath-to-Path contracts are not the remaining blocker. The last two-arm match receives the erased `Pure.call(rels)` result and explicitly validates each binding. Existing six controls established: direct successful erased Result[Int] returns 11; broad Error is observable with message "boom"; typed Result[Int,Str] retains Str; require(Error) on that Str produces a schema failure; a plain Int with only Ok/Err arms produces runtime match-no-arm; the scalar form with explicit else still refuses the Error schema. The following five **new native exact-c693 vs exact-b293** controls independently separate the structural gates.


### typed-handle

SHA-256 `18fe2244a9bdccaaf1762415fb3067ab137da0c9143acc7f5eea7d1474892ff6`.

```xsh
pure failed() -> Result[Int, Str] {
  Err("boom")
}
let dynamic: Pure = failed
let value: Any = dynamic.call()
print "returned"
```

Rust 0, `returned\n`; ZXSH 2, `this Pure handle result contract is not supported by zxsh yet`. No match syntax here, so this isolates a separate erasure gate.

### typed-direct

SHA-256 `9ffa882ea77bd176b2975990372c1dc7cbe2cdc7ace6d4a1092dc493b0a41f52`.

```xsh
let result: Result[Int, Str] = Err("boom")
let dynamic: Any = result
match dynamic {
  Ok(_) => print "ok"
  Err(error) => print ${error.require(Str)?}
  else => print "not result"
}
```

Rust 0, `boom\n`; ZXSH 2, `erasing a typed error or Result is not supported by zxsh yet`.

### ordinary-error-match

SHA-256 `d543da11da10ba09ea3937085e70a533f664293013d760b1883cea721f488b15`.

```xsh
pure failed() -> Result[Unit] { error.fail("boom") }
let r = failed()
match r {
  Ok(_) => print "ok"
  Err(error) => {
    let ordinary: Any = error
    match ordinary {
      Ok(_) => print "bad ok"
      Err(_) => print "bad err"
      else => print "ordinary Error"
    }
  }
}
```

Rust 0, `ordinary Error\n`; ZXSH 2, typed Error/Result erasure unsupported. An erased Error itself is not an Err constructor.

### schema-error

SHA-256 `6abeb8ee32dc411d2b32c1508791d05954ec4fc9231c303c1ba91efdc187bc92`.

```xsh
let dynamic: Any = "not an error"
match dynamic.require(Error) {
  Ok(_) => print "accepted"
  Err(e) => print ${e.message}
}
```

Rust 0, `schema check failed at $: expected Error, found Str\n`; ZXSH 2, opaque schema unsupported followed by unsupported match subject.

### plain-fallback

SHA-256 `bc96907ad3edb8d8242b6ec04761bba754e4bd5aa1acde944514d04a56041d1a`.

```xsh
pure ordinary() -> Int { 5 }
let dynamic: Pure = ordinary
match dynamic.call() {
  Ok(_) => print "ok"
  Err(_) => print "err"
  else => print "else"
}
```

Both 0, `else\n`. Existing scalar path already handles a plain non-Result catch-all. Preserve it.


## Source root cause and proposed next slice

- `checkResultMatch` rejects Any in specialized two-arm statements. `scalarMatchType` instead constructs a checked `Result[Result[Any]]`, narrows to `Result[Any]` and labels Err binding Error. Merely routing the statement through this path would misrepresent typed failures.
- `descriptorContainsTypedError` treats typed Result, Error and nominal errors as non-erasable. `assignableAt` disallows them as Any, and `checkPureHandleContracts` plus `verify.checkCallEntrypoints` independently refuse typed Result returns from Pure even after parsing/checker match support. Do not just remove these global restrictions.
- `isOpaqueReference` marks Error, checker schema method refuses opaque reference, verifier `any_require` rejects same. Evaluator `holds(.failure)` currently accepts every result_fail or typed_error. This carrier is also used for the actual Err constructor. Ordinary erased Error must not match Err, and typed Err(Str) must remain Str. Permitting all result_fail as Error is unsound.
- Implement an explicit tagged dynamic Error-value representation (or equivalently a checked erased wrapper preserving ordinary Error vs Result constructor shape). Shared dynamic constructor matching should evaluate the subject once, test the runtime constructor before projecting, bind success/failure payloads with their actual checked/erased type, and preserve existing catch-all and no-arm semantics. Err projection preserves typed string/null/nested payload or broad annotated Error, including cause/context. For typed nominal/error-family payloads that the representation cannot yet safely erase, explicitly retain the existing hold; do not invent identity casts or blanket schema exceptions. Narrow admission for demonstrably representable typed Result return domains must agree in both checker and verifier. Error schema only succeeds against actual Error-value identity, never generic result_fail, and must render the original expected/found diagnostic.

Acceptance: original unchanged native RelPath test, all six previous and five new controls, nominal/context/cause/Err-rethrow semantics, no duplicate evaluation, typed-result payload mismatch and plain/typed Error vs constructor negatives, verifier hostile malformed IR, and unchanged protected outcomes. Do not mix with #226. This is a substantive dynamic-value representation seam, not a two-line checker refusal deletion. Implementation intentionally deferred until semantic compiler ownership is free.
