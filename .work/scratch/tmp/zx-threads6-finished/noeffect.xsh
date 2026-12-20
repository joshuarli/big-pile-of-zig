proc pick() [error] -> Int { process.threads()? |> count() }
print ${pick()}
