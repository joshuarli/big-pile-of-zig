proc f(choice: Bool) [] -> Str {
 var value: Str? = "ok"
 let available = value != null
 if choice { value = null; return "early" }
 guard available else { value = null; return "missing" }
 let result: Str = value
 result
}
print ${f(false)} ${f(true)}
