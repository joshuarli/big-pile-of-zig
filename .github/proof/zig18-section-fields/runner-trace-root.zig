const std = @import("std");
noinline fn deliberateFailure() error{CompatControlFailure}!void {
    return error.CompatControlFailure;
}
test "trace control deliberate failure" {
    try deliberateFailure();
}
