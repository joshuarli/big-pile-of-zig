type Inner = {value: Str?}
type Outer = {inner: Inner}
var outer: Outer = {inner: {value: "ready"}}
let available = outer.inner.value != null
outer.inner = {value: null}
guard available else { exit 1 }
let value: Str = outer.inner.value
