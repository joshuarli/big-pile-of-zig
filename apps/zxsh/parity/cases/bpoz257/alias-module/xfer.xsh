##! Transfer types.
## A request.
export type Req = {url: Str, timeout: Int?}
## A request with a default.
export type Def = {url: Str, retries: Int = 4}
