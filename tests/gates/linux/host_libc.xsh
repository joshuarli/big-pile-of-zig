##! Discover an actual supported direct Linux host libc, not the static XSH libc.
##! A native dynamic host reporter must agree with the other available witnesses.

## One observed dynamic ELF and the resolved target-native loader it requires.
export type Witness = {family: Str, loader: Path, reporter: Path}

## Capability contract for the explicitly supported direct-host profile.
export type Identity = {family: Str, version: Str, loader: Path}

pure invalid(message: Str) -> Error {
  error.failure(f"direct host libc: {message}; use the admitted container qualification route for unsupported hosts")
}

pure compatible(info: ElfInfo, machine: Str) -> Bool {
  info.class == "ELF64" and info.endian == "little" and info.machine == machine
}

## Classify a native dynamic reporter and its actual loader. Static or
## standalone-loader executables are non-witnesses. Optional non-ELF system
## paths (including scripts) are never executed and are not witnesses.
## root is "/" for live discovery; fixture roots permit read-only ELF checks.
export proc inspect_donor(donor: Path, machine: Str, root: Path, required: Bool) -> Result[Witness?, Error] {
  guard machine in ["x86_64", "aarch64"] else { return Err(invalid("unsupported native architecture")) }
  if (donor.kind(follow_symlinks: true)? ?? "") != "file" {
    return Err(invalid(f"missing actual gate executable {donor}")) when required
    return Ok(null)
  }

  let info = elf.inspect(donor) ?? {
    return Err(invalid(f"cannot inspect actual gate executable {donor}: {.message}")) when required
    return Ok(null)
  }
  guard compatible(info, machine) else {
    return Err(invalid(f"reporter is not a target-native little-endian ELF64: {donor}"))
  }
  return Ok(null) when info.interpreter.is_empty()
  guard info.interpreter.starts_with("/") and ".." not in info.interpreter.split("/") else {
    return Err(invalid(f"invalid dynamic loader path for {donor}"))
  }
  let interpreter = fp"{info.interpreter}"
  let musl = f"ld-musl-{machine}.so.1"
  let glibc = if machine == "x86_64" { "ld-linux-x86-64.so.2" } else { "ld-linux-aarch64.so.1" }
  let family = if interpreter.name() == musl and f"libc.musl-{machine}.so.1" in info.needed {
    "musl"
  } else {
    guard interpreter.name() == glibc and "libc.so.6" in info.needed else {
      return Err(invalid(f"unrecognized or mixed dynamic loader for {donor}: {interpreter}"))
    }
    "glibc"
  }
  let loader_path = if root == p"/" { interpreter } else { fp"{root}{info.interpreter}" }
  let loader = elf.inspect(loader_path) ?? {
    return Err(invalid(f"cannot inspect host loader {loader_path}: {.message}"))
  }
  guard compatible(loader, machine) and loader.interpreter.is_empty() else {
    return Err(invalid(f"host loader is not target-native: {loader_path}"))
  }
  let soname = if family == "musl" { f"libc.musl-{machine}.so.1" } else { glibc }
  guard loader.soname == soname else {
    return Err(invalid(f"host loader SONAME conflicts with reporter {donor}"))
  }
  Ok(Witness(family:, loader: loader_path.resolve()?, reporter: donor.resolve()?))
}

## Require an unambiguous loader and libc family from all available witnesses.
export pure select(witnesses: List[Witness]) -> Result[Witness, Error] {
  guard ! witnesses.is_empty() else {
    return Err(invalid("no supported native dynamic host libc reporter (static or non-ELF witnesses)"))
  }
  let first = witnesses[0]
  for item in witnesses {
    if item.family != first.family or item.loader != first.loader {
      return Err(invalid(f"mixed host libc reporters: {first.reporter} and {item.reporter}"))
    }
  }

  Ok(first)
}

## An absolute system getconf may be a /bin -> /usr/bin alias, but never
## another executable, nested directory, or string-prefix look-alike.
export pure system_getconf(query: Path) -> Bool {
  query in [p"/usr/bin/getconf", p"/bin/getconf"]
}

proc glibc_version(reporters: List[Witness], selected: Witness, machine: Str) -> Result[Str, Error] {
  let matches = [item for item in reporters if item.family == "glibc" and item.loader == selected.loader]
  guard ! matches.is_empty() else {
    return Err(invalid("glibc requires an absolute native system getconf linked to the observed loader"))
  }
  let query = matches[0].reporter
  guard system_getconf(query) else {
    return Err(invalid(f"getconf resolves outside the supported system binary directories: {query}"))
  }
  let current = inspect_donor(query, machine, p"/", true)?
  guard let verified = current else { return Err(invalid(f"getconf is not a dynamic native reporter: {query}")) }
  guard verified.reporter == query and verified.family == "glibc" and verified.loader == selected.loader else {
    return Err(invalid(f"getconf no longer matches the observed native loader: {query}"))
  }
  let result = run.capture --text $query GNU_LIBC_VERSION
  guard result.status.exited_with(0) else { return Err(invalid(f"{query} GNU_LIBC_VERSION failed")) }
  let fields = result.stdout.trim().split(" ")
  guard fields.len() == 2 and fields[0] == "glibc" and rx"^[0-9]+(\.[0-9]+)+$".matches(fields[1]) else {
    return Err(invalid(f"{query} returned an invalid libc version"))
  }
  Ok(fields[1])
}

## Observe the actual gate executable plus fixed native system reporters.
## The gate shell is context, not the sole authority. No PATH probe, Python,
## or static-XSH libc identity is used. Dynamic conflicting witnesses fail.
export proc observe(gate: Path) -> Result[Identity, Error] {
  let host = system.uname()?
  guard host.sysname == "Linux" else { return Err(invalid("Linux host required")) }
  for name in ["LD_PRELOAD", "LD_LIBRARY_PATH", "LD_AUDIT", "LD_TRACE_LOADED_OBJECTS"] {
    guard env.get_or(name, "")? == "" else {
      return Err(invalid(f"ambiguous dynamic loader environment override: {name}"))
    }
  }

  guard gate.starts_with(p"/") else { return Err(invalid("gate executable must be absolute")) }
  var witnesses: List[Witness] = []
  if let witness = inspect_donor(gate, host.machine, p"/", true)? { witnesses += [witness] }
  for path in [p"/bin/sh", p"/usr/bin/env", p"/bin/env"] {
    if let witness = inspect_donor(path, host.machine, p"/", false)? { witnesses += [witness] }
  }

  var reporters: List[Witness] = []
  for path in [p"/usr/bin/getconf", p"/bin/getconf"] {
    if let witness = inspect_donor(path, host.machine, p"/", false)? {
      witnesses += [witness]
      reporters += [witness]
    }
  }

  let selected = select(witnesses)?
  let version = if selected.family == "musl" { "1" } else { glibc_version(reporters, selected, host.machine)? }
  Ok(Identity(family: selected.family, version:, loader: selected.loader))
}
