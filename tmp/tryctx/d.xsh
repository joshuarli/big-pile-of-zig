proc f() [process, error] -> Result[Str] { run.text printf hi }
print (f()?)
