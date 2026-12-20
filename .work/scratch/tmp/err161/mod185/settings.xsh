##! Settings.
## Settings with a default.
export type Settings = {name: Str, level: Int = 1}
## No default.
export type Bare = {name: Str, level: Int}
## A port.
export type Port = Int range 1..=65535
