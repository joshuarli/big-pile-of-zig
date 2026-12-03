##! Helper module for implicit Result return coverage.

## Builds the fixed value through an implicit Result tail.
export proc build() [error] -> Result[List[Str], Error] {
  let built = ["ok"]
  built
}
