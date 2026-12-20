err[zxsh.unsupported]: a union of these types is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:9:13
  type Item = Union[Named, List[Str], Int, Str, Path]
              ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a union of these types is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:91:16
  type Payload = Union[Str, Path, List[Str], Bytes]
                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.pattern-capitalized-binding]: `Int` would bind a new name that matches anything; write `is Int` for an error facet, `Family.Int` for a variant, or a lowercase name to bind
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:50:16
    if value is (Int | Float) {
                 ^^^ `Int` would bind a new name that matches anything; write `is Int` for an error facet, `Family.Int` for a variant, or a lowercase name to bind

err[check.pattern-capitalized-binding]: `Float` would bind a new name that matches anything; write `is Float` for an error facet, `Family.Float` for a variant, or a lowercase name to bind
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:50:22
    if value is (Int | Float) {
                       ^^^^^ `Float` would bind a new name that matches anything; write `is Float` for an error facet, `Family.Float` for a variant, or a lowercase name to bind

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:51:37
      let number: Union[Int, Float] = value
                                      ^^^^^ expected Union[Int, Float], found Union[Int, Float, Str]
note: a union value is a Union[Int, Float] only after `value is Union[Int, Float]` or a `name is Union[Int, Float]` match arm proves it

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:55:3
    value
    ^^^^^ expected Str, found Union[Int, Float, Str]
note: a union value is a Str only after `value is Str` or a `name is Str` match arm proves it

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:76:3
    word
    ^^^^ expected Str, found Union[Str, Path]
note: a union value is a Str only after `value is Str` or a `name is Str` match arm proves it

err[check.pattern-capitalized-binding]: `Str` would bind a new name that matches anything; write `is Str` for an error facet, `Family.Str` for a variant, or a lowercase name to bind
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:111:18
    if payload is (Str | Path) {
                   ^^^ `Str` would bind a new name that matches anything; write `is Str` for an error facet, `Family.Str` for a variant, or a lowercase name to bind

err[check.pattern-capitalized-binding]: `Path` would bind a new name that matches anything; write `is Path` for an error facet, `Family.Path` for a variant, or a lowercase name to bind
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:111:24
    if payload is (Str | Path) {
                         ^^^^ `Path` would bind a new name that matches anything; write `is Path` for an error facet, `Family.Path` for a variant, or a lowercase name to bind

err[zxsh.unsupported]: a value conditional with no completing branch is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:112:12
      return if payload is Path { payload.name() } else { payload.trim() }
             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:149:50
    let items: List[Item] = [{name: "n", size: 2}, ["a", "b"], 2, "s", p"/tmp/p"]
                                                   ^^^^^^^^^^ expected Record, found List[Str]

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:149:62
    let items: List[Item] = [{name: "n", size: 2}, ["a", "b"], 2, "s", p"/tmp/p"]
                                                               ^ expected Record, found Int

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:149:65
    let items: List[Item] = [{name: "n", size: 2}, ["a", "b"], 2, "s", p"/tmp/p"]
                                                                  ^^^ expected Record, found Str

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:149:70
    let items: List[Item] = [{name: "n", size: 2}, ["a", "b"], 2, "s", p"/tmp/p"]
                                                                       ^^^^^^^^^ expected Record, found Path

err[zxsh.unsupported]: this match pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:166:7
        UnionTagSome(number) => assert number == 7
        ^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.unresolved-name]: unresolved name `number`
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:166:38
        UnionTagSome(number) => assert number == 7
                                       ^^^^^^ unresolved name

err[check.pattern-type]: tag pattern `UnionTagEmpty` is for type `UnionTagChoice`, but value has type `Union[UnionTagChoice, Str]`
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:167:7
        UnionTagEmpty => assert false, "unexpected empty choice"
        ^^^^^^^^^^^^^ tag pattern `UnionTagEmpty` is for type `UnionTagChoice`, but value has type `Union[UnionTagChoice, Str]`

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:198:14
    let seen = match current {
               ^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a non-scalar schema argument is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:248:25
    assert number.require(Word) is Err(_)
                          ^^^^ unsupported

err[check.pattern-capitalized-binding]: `Str` would bind a new name that matches anything; write `is Str` for an error facet, `Family.Str` for a variant, or a lowercase name to bind
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:253:19
    assert file is (Str | Path)
                    ^^^ `Str` would bind a new name that matches anything; write `is Str` for an error facet, `Family.Str` for a variant, or a lowercase name to bind

err[check.pattern-capitalized-binding]: `Path` would bind a new name that matches anything; write `is Path` for an error facet, `Family.Path` for a variant, or a lowercase name to bind
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:253:25
    assert file is (Str | Path)
                          ^^^^ `Path` would bind a new name that matches anything; write `is Path` for an error facet, `Family.Path` for a variant, or a lowercase name to bind

err[check.dynamic-boundary]: unchecked Any cannot establish Union[Str, Path]; validate with `.require(Type)` or use a checked type pattern
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/union-types.xsh:254:19
    assert describe(file) == "file x"
                    ^^^^ unchecked Any cannot establish Union[Str, Path]; validate with `.require(Type)` or use a checked type pattern
help: validate the dynamic value as Union[Str, Path] -> .require()?
xsht check: 1 file in 0.01s (thread time by stage: discover 0.00s, load 0.00s, check 0.01s)
