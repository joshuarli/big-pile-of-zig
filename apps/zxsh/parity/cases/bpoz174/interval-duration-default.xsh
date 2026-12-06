pure select(value: Duration?) -> Duration { value ?? 0ms }
print (select(null)) (select(21ms))
