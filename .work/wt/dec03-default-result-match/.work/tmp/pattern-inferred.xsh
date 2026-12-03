pure pick(r) { { answer: match r { Err(_) => 0, Ok(x) => x } } }
print ${pick(Ok(4)).answer}
