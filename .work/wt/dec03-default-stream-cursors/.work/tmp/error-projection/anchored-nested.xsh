pure length(value) { value.inner.len() }
pure take(xs: List[Int]) -> Int { xs.len() }
pure use_field(value) { take(value.inner) }
print ${use_field({inner: []})}
