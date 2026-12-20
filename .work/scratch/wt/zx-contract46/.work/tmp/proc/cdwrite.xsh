##! Runtime cwd checks.
## The current path.
export proc current() [fs, error] -> Result[Path, Error] { fs.cwd()? }
