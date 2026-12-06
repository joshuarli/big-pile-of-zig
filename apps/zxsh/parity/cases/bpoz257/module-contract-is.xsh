type TypeContractModule = module {
  export let name: Str
  export optional let description: Str
  export pure label(value: Str) -> Str
}
type TypeContractExactModule = exact module {
  export let name: Str
  export pure label(value: Str) -> Str
}
type TypeContractSmallModule = exact module { export let name: Str }
type TypeContractWrongModule = module { export let label: Str }

test test_modules { |ctx|
  let root = test.temp_dir(ctx, name: "type-module")?
  let file = fp"{root}/module.xsh"
  file.write("""##! A runtime type-check fixture.
## The module name.
export let name = "borrowed"
## Labels a value.
export pure label(value: Str) -> Str { value }
""")
  let loaded: Any = module.load(file)?
  assert [
    loaded is TypeContractModule,
    loaded is TypeContractExactModule,
    loaded is TypeContractSmallModule,
    loaded is TypeContractWrongModule,
  ] == [true, true, false, false]
  let other: Any = 3
  assert ! (other is TypeContractModule)
}
