type Input = {inner: List[Int]}
pure consume(value: Input) -> Int { value.inner.len() }
print ${consume({inner: []})}
