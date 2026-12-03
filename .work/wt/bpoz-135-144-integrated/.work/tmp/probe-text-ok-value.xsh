pure take(r: Result[Int]) -> Int { if let Ok(x) = r { x } else { 0 } }
print ${take(Ok(9))}
