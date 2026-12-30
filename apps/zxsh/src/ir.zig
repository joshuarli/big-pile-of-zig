//! The indexed program: fixed-size instruction rows and side pools. Lowering
//! builds it from checker facts; `verify` must accept it before the
//! evaluator, which trusts its invariants, may run it.

const std = @import("std");
const Span = @import("source.zig").Span;
pub const ModuleOrigin = @import("module_origin.zig").Row;

pub const types = struct {
    const source = @import("types.zig");
    pub const Type = source.Type;
    pub const Field = source.Field;
    pub const ErrorFamily = source.ErrorFamily;
    pub const Desc = source.RuntimeDesc;
    pub const View = source.RuntimeView;
};
pub const Type = types.Type;
pub const ScriptArguments = enum { text, bytes };
pub const SchemaPolicy = @import("ast.zig").SchemaPolicy;

pub const none: u32 = std.math.maxInt(u32);
pub const main_call_arity: u32 = 1 << 31;
pub const main_rest_arity: u32 = 1 << 30;
/// Recovery policy for a retry attempt. Ordinary try blocks use policy zero.
pub const retry_recovery: u32 = 1;
/// Result propagation to the current retry attempt's result slot.
pub const retry_propagation: u32 = 2;
/// A `result_fail` with this `c` builds XSH's `test-skip` error.
pub const test_skip_failure: u32 = 1;
/// A `recovery_end` with this `d` leaves its recovery early. It sits in the
/// run of scope exits before a loop transfer's jump out of the range.
pub const recovery_exit: u32 = 1;
/// A `defer_register` that runs its action only when the scope exits with an error.
pub const defer_on_error: u32 = 1;
/// Result propagation that fails the program even where the enclosing pure function returns no Result.
pub const fatal_propagation: u32 = 3;
/// Operand order follows process.command_argv, including trailing same_group
/// and env_clear. An omitted option is encoded as none.
pub const process_command_operands = 17;
/// The item after them in a plan from `process.with_credentials`: a list of
/// the uid, the gid and the supplementary groups.
pub const process_command_credentials = process_command_operands;
/// The item after that in a plan from `FsRoot.command`: the open executable.
pub const process_command_executable = process_command_credentials + 1;

pub const TextTransform = enum(u32) { reverse, count_words, translate, delete, squeeze };

/// `bit_*` and `clear_bits` work on non-negative sets; `word_*` on all 64 bits.
pub const IntBitset = enum(u32) { bit_and, bit_or, clear_bits, word_and, word_or, word_xor, word_shl, word_shr, word_sar };

pub const HookSignal = enum(u32) { hangup, interrupt, quit, terminate, user1, user2, alarm, cpu_limit, file_size_limit };

pub const hook_signal_count = 9;

pub fn hookSignalNumber(signal: HookSignal) u8 {
    return @intCast(@intFromEnum(switch (signal) {
        .hangup => std.posix.SIG.HUP,
        .interrupt => std.posix.SIG.INT,
        .quit => std.posix.SIG.QUIT,
        .terminate => std.posix.SIG.TERM,
        .user1 => std.posix.SIG.USR1,
        .user2 => std.posix.SIG.USR2,
        .alarm => std.posix.SIG.ALRM,
        .cpu_limit => std.posix.SIG.XCPU,
        .file_size_limit => std.posix.SIG.XFSZ,
    }));
}

pub fn hookSignalFromNumber(number: u8) ?HookSignal {
    return switch (number) {
        @intFromEnum(std.posix.SIG.HUP) => .hangup,
        @intFromEnum(std.posix.SIG.INT) => .interrupt,
        @intFromEnum(std.posix.SIG.QUIT) => .quit,
        @intFromEnum(std.posix.SIG.TERM) => .terminate,
        @intFromEnum(std.posix.SIG.USR1) => .user1,
        @intFromEnum(std.posix.SIG.USR2) => .user2,
        @intFromEnum(std.posix.SIG.ALRM) => .alarm,
        @intFromEnum(std.posix.SIG.XCPU) => .cpu_limit,
        @intFromEnum(std.posix.SIG.XFSZ) => .file_size_limit,
        else => null,
    };
}

pub fn hookSignalName(signal: HookSignal) []const u8 {
    return switch (signal) {
        .hangup => "HUP",
        .interrupt => "INT",
        .quit => "QUIT",
        .terminate => "TERM",
        .user1 => "USR1",
        .user2 => "USR2",
        .alarm => "ALRM",
        .cpu_limit => "XCPU",
        .file_size_limit => "XFSZ",
    };
}

pub fn defaultHookSignalStatus(number: u8) u8 {
    if (number == @intFromEnum(std.posix.SIG.INT) or number == @intFromEnum(std.posix.SIG.TERM)) return 3;
    return @intCast(@min(255, 128 + @as(u16, number)));
}

pub const Op = enum(u16) {
    register_hook,
    /// a = dst, b = int pool index
    const_int,
    enum_new,
    enum_is,
    enum_field,
    match_no_arm,
    const_float,
    const_unsigned,
    require_uint,
    require_uint_schema,
    require_uint_list,
    require_fs_entry_list,
    require_uint_record,
    result_ok,
    result_fail,
    result_cause,
    result_context,
    typed_error_new,
    result_error,
    result_error_value,
    is_error_variant,
    error_field,
    is_result_fail,
    result_propagate,
    result_unwrap,
    result_value,
    scope_enter,
    scope_leave,
    /// Registers action instructions a through b. When d is present, the action owns
    /// temporary slots from d up to the exclusive bound in defer_end.a.
    defer_register,
    defer_end,
    resource_enter,
    env_enter,
    /// b = cd block span before a trailing propagation operator.
    cwd_enter,
    tempdir_enter,
    scope_entered,
    /// a = 1 for a directory scope, 0 for other resource contexts.
    context_register,
    stream_open,
    /// Runtime default of a stream or an ordinary direct call. a = parameter
    /// slot, b = target when supplied, c = target when omitted.
    stream_default,
    /// The ordinary callee has completed every omitted parameter initializer.
    call_defaults_ready,
    /// Starts reading a stream until its scope ends: a = the cursor to pull,
    /// b = the stream, c = StreamReader. A saved listing starts from its
    /// beginning each time.
    stream_own,
    /// Starts hashing what a stream yields: a = cursor, b = algorithm,
    /// c = length in bits or none. The cursor carries the state.
    digest_begin,
    /// a = cursor, b = chunk
    digest_update,
    /// a = dst (`Digest`), b = cursor
    digest_end,
    /// a = dst (Bool), b = stream: whether a producer of the script makes it.
    stream_scripted,
    /// Starts a host call that reads a producer of the script, and runs it until
    /// it needs a chunk or has ended: a = the slot that `feed_end` gives the
    /// result, b = operands, c = host.Call. The stream among them carries the call.
    feed_begin,
    /// a = dst (Bool), b = cursor: whether the call needs a chunk.
    feed_wants,
    /// a = cursor, b = chunk, or none at the end of the stream
    feed_push,
    /// a = dst, b = cursor
    feed_end,
    stream_next,
    list_to_queue,
    stream_push,
    stream_yield,
    sqlite_open,
    sqlite_close,
    sqlite_execute,
    sqlite_query,
    sqlite_begin,
    sqlite_commit,
    sqlite_rollback,
    sqlite_in_transaction,
    /// a = dst, b = string pool index
    const_str,
    regex_matches,
    regex_captures,
    str_byte_len,
    str_count_chars,
    str_count_lines,
    str_lines,
    str_split,
    str_fields,
    str_wrap,
    str_transform,
    int_float,
    float_ceil,
    float_pow,
    str_parse_float,
    float_atan2,
    int_bitset,
    float_format_number,
    str_byte_at,
    bytes_get,
    str_scalar_at,
    str_byte_slice,
    bytes_slice,
    bytes_base64,
    str_starts_with,
    str_replace,
    str_trim,
    /// a = dst Str, b = displayed Str, c = int pool index of the width, d = `ast.Pad` kind
    str_pad,
    str_upper,
    str_lower,
    const_unit,
    any_require,
    bytes_from_text,
    bytes_from_ints,
    bytes_unpack_be,
    bytes_utf8,
    process_command,
    process_run,
    process_exit_code,
    /// `spawn`: a = Result[ProcessHandle], b = operands (argv words, or
    /// the plan when c is 1).
    /// a = Result[ProcessHandle] destination, b = operands as for `run`,
    /// c = RunFlags, or `none` when b holds a single Command operand
    spawn,
    /// a = operand value, b = SpawnOperandCheck
    spawn_operand_check,
    /// a = Str destination, b = List of argv items for an environment word
    spawn_env_list,
    /// A ProcessHandle or `process` module operation: a = result, b =
    /// operands, c = ProcessCall, d = which optional operands are present.
    process_call,
    map_new,
    map_collect,
    map_get,
    map_len,
    map_keys,
    map_entries,
    map_values,
    list_nonempty,
    record_keys,
    str_parse_int,
    str_parse_uint,
    path_convert,
    text_convert,
    path_interpolate,
    path_parent,
    path_dirname,
    path_normalize,
    path_name,
    path_basename,
    glob_literal,
    process_script_path,
    env_path_value,
    env_path_change,
    env_get,
    env_set,
    fs_cwd,
    fs_open_root,
    fs_lock_field,
    fs_root_read,
    fs_root_metadata,
    fs_root_readlink,
    /// a = dst Result, b = operand list of the receiver and arguments (`host.operandCount`), c = `host.Call`
    host_call,
    path_read_text,
    path_read_bytes,
    path_read_prefix,
    path_read_lines,
    path_touch_from,
    path_resolve,
    path_stream,
    path_lines_open,
    path_exists,
    /// a = dst (`Result[Unit]`), b = path, c = data, d = mode or none
    path_write,
    /// As `path_write`, replacing the file atomically; d is none.
    path_write_atomic,
    /// a = dst (`Result[Unit]`), b = path
    path_mkdir,
    /// a = dst, b = 0 or 1
    const_bool,
    /// a = dst, b = src (same type), c = lexical scopes crossed to dst
    copy,
    /// Same operands and ownership transfer as copy, for a stream.
    stream_copy,
    /// a = dst, b = global. Fails when the global's initializer has not run
    /// yet, which a function called before it can observe.
    load_global,
    /// a = global, b = src
    store_global,
    check_global_write,
    /// a = dst, b = lhs, c = rhs; all Int; fails on overflow
    add,
    sub,
    mul,
    /// also fails on a zero divisor
    div,
    rem,
    /// a = dst, b = src; Int; fails on overflow
    neg,
    /// a = dst, b = lhs, c = rhs; all Str
    concat,
    /// a = dst, b = src; Bool
    not,
    /// a = dst (Bool), b, c of one type (Int, Bool or Str)
    eq,
    ne,
    /// a = dst (Bool), b, c both Int or both Str
    lt,
    le,
    gt,
    ge,
    /// a = dst (Str), b = src (Int, Bool or Str)
    display,
    /// a = dst (`Null` or an optional)
    const_null,
    /// a = dst (Bool), b = src (`Null` or an optional): whether it is null
    is_null,
    /// a = dst (Bool), b = needle, c = haystack: a Str within a Str, or an
    /// item within a list
    contains,
    /// a = dst, b = src: a narrowed read. From `T?` to `T`, or from a union
    /// to one of its members or to a union of some of them, as the
    /// checker's facts proved. A value of another kind fails as an internal
    /// error.
    unwrap,
    /// a = dst (Bool), b = src (a union), c = member type: whether the value
    /// is of that member
    is_type,
    /// Ends the running test: b = 0 skips it, 1 fails it; a = message (Str)
    /// or `none`.
    test_stop,
    /// a = test context record, b = replacement Duration.
    test_timeout,
    test_error_kind,
    /// `test.run_script(...)?` (c = 0) or `test.expect(...)?` (c = 1): runs a
    /// script through the native test host. a = dst (the output record),
    /// b = extra index of seven slots, each `none` when omitted: context,
    /// source, status, stdout fragments, stderr fragments, args, name. Its
    /// failures propagate with a pair of spans; an unmet expectation fails
    /// like an assertion.
    test_script,
    test_script_io,
    test_temp,
    module_load,
    module_check,
    /// a = result, b = handle, c = extra (contract, method, count, slots),
    /// d = `call_observe_result` as for `call`.
    module_call,
    module_value,
    module_get,
    module_callable,
    /// a = target instruction, relative to the function's code
    jump,
    /// a = cond (Bool), b = target if true, c = target if false
    branch,
    /// a = dst (callee return type, `none` for Unit, or `Result[Unit]` for
    /// a proc's observed Unit completion), b = function, c = extra
    /// pool index of the argument count followed by argument slots, d =
    /// `call_observe_result` when the caller uses a Result without immediate propagation
    call,
    /// a = src, or `none` for a Unit function; d = 1 for a worker's
    /// return from its enclosing function, otherwise `none`.
    ret,
    /// a = 0 for stdout, 1 for stderr; b = extra index (count, Str slots)
    print,
    io_stdin_bytes,
    random_bytes,
    io_write_stderr,
    io_write_stdout,
    io_write_stdout_bytes,
    io_flush_stdout,
    /// a = extra index (count, slots): the Str argv, then the Duration
    /// timeout, the List[Int] accepted exit codes and the Str stdin, stdout
    /// and stderr redirection paths that the RunFlags in b mark present
    run,
    /// a = dst, b = extra index laid out as `run`'s, c = RunFlags,
    /// d = ast.RunForm
    run_capture,
    /// a = result slot, d = RunForm. Both are none for statements,
    /// which inherit stdout unless the final stage redirects it.
    run_pipeline_capture,
    /// a = dst Bool, b = Status, c = StatusTest, d = the Int exit code for
    /// `exited_with`
    status_test,
    /// a = dst Str, b = Status: "exit", "signal" or "exec"
    status_kind,
    status_segments,
    /// a = Stream or its startup Result, b = run operands, c = bytes,
    /// d = RunFlags. A Result must finish its own recovery region.
    run_stream,
    /// b = assertion pool index. Always fails with `AssertionError.Failed`;
    /// lowering reaches it only on the path where the condition was false.
    assert,
    assert_capture,
    assert_compare_detail,
    assert_join_detail,
    assert_skip_detail,
    /// b = message string index. Always fails with a runtime `type-error`;
    /// XSH reports these operand combinations when the statement runs.
    /// a = status (Int)
    exit,
    /// a = status (Int), or `none` for status 0; ends the entry function
    halt,
    /// a = dst (Int), b = list
    list_len,
    list_join,
    /// a = dst (item), b = list, c = index (Int). Fails on an index outside
    /// the list, which lowering never produces.
    list_get,
    /// `list.get(index)?`: as `list_get`, but an index outside the list is
    /// an `Err` propagated to the script, located at `span` (the call) and
    /// `span + 1` (the `?`). d = list_get_try_result_body for a real
    /// ordinary Result-returning function body, not an unresolved default.
    list_get_try,
    list_get_result,
    /// `list[index]`: a = dst (item), b = list, c = index (Int).
    /// d = list_index_from_end for a negative literal. An out-of-range index fails.
    list_index,
    list_place_get,
    /// d = list_set_extend for indexed List compound assignment, otherwise none.
    list_set,
    /// a = dst (map), b = extra index (map, key, value and further pairs of the two, set in that
    /// order). Changes the map in place when a is that
    /// map's own slot and nothing else holds it, and copies it first otherwise. d = a global that
    /// holds the map as well and takes the result, or none. a must then be the map's slot and is
    /// left empty, so that a loop which rebinds a global keeps its map unshared.
    map_set,
    map_remove,
    /// As `map_set`, but appends the value to the key's list.
    map_push,
    map_merge,
    /// a = dst (list), b = extra index (count, item slots)
    list_new,
    slice,
    list_tail,
    cli_call,
    cli_value,
    cli_present,
    cli_selected,
    cli_validate,
    /// a = dst (record), b = extra index (count, one slot per field in the
    /// record type's sorted field order, then c spread sources in source order)
    record_new,
    /// a = dst (field type), b = record, c = field position
    field_get,
    field_get_result,
    record_get,
    record_read,
    field_set,
    /// a = dst, b = lhs, c = rhs; one list type. In place and d as in `map_set`.
    list_concat,
    /// a = list slot, read and written; b = list of the same type, whose
    /// items are appended. Appends in place when nothing else holds the
    /// list, and copies it first otherwise. c = lexical scopes crossed to a.
    list_extend,
    /// a = global, b = list slot: `list_extend` on a global
    list_extend_global,
    /// `env.int(name, fallback)?`: a = dst (Int), b = name (Str),
    /// c = fallback (Int). Its errors propagate as `list_get_try`'s do,
    /// with the same pair of spans.
    env_int,
    time_now,
    time_millis,
    retry_sleep,
    /// a = dst (Bool), b = the pause (Duration) before the next attempt of a
    /// `retry`: dst is false if a stop signal ended the `retry` in it.
    retry_pause,
    /// a = dst (Bool): in every round of a comprehension over characters or
    /// bytes, whether it goes on. After a stop signal it ends with what it has.
    round_goes_on,
    /// a = a Status that XSH takes for one here, b = the message that says so,
    /// `none` for a returned one. Fails if a signal ended its command.
    require_status,
    /// a = dst (Int), b = src (Int): dst = src + 1, used for loop counters;
    /// fails on overflow
    inc,
    /// b = start, c = end, both Int. Rejects a range beyond XSH's size bound.
    range_bounds,
    /// a = list (List[Str]), b = parameter count. Fails unless the list has
    /// exactly that many items: the script's arguments cannot bind to
    /// `proc main`'s fixed parameters.
    main_arity,
    main_cast_arg,
    main_list_str,
    /// a = optional Int byte offset, b = Str receiver, c = needle and optional start slots
    str_find,
    /// a = slot whose type identifies the callable declaration.
    const_function_ref,
    const_pure_handle,
    const_proc_handle,
    const_closed_callable,
    closed_call,
    pure_call,
    proc_call,
    list_sort,
    table_print,
    str_ends_with,
    list_sum,
    list_min,
    list_max,
    set_from_list,
    set_empty,
    /// a = a list, map or set slot that lowering does not read again. Leaves it empty, so that a
    /// finished read of a global does not make the next update of it copy.
    forget,
    /// a = dst, b = set, c = item. In place and d as in `map_set`.
    set_add,
    set_remove,
    set_to_list,
    set_union,
    set_intersect,
    set_difference,
    extrema_choose,
    empty_stream,
    failure_message,
    failure_kind,
    stream_limit,
    /// A deferred block's stream, or Result of one, that ended with the scope the block belongs to.
    stream_end,
    stream_propagate,
    within_begin,
    /// For retry recovery, d = 1 preserves the attempt origin for an
    /// immediately propagated retry; otherwise d = none.
    recovery_begin,
    recovery_end,
    map_reduce,
    map_index,
    list_sort_by,
    group_append,
    worker_count,
    /// a = output List, b = input List, c = worker count or none for the host default, d = callback function.
    par_map,
    list_take,
    reduce_key,
    reduce_options,
    bytes_chunks,
    text_lines,
    json_lines,
    json_get,
    json_decode,
    json_edit, // d is the replacement slot, or none for remove.
    pipeline_list,
    observer_propagate,
    is_result_error_variant,
    is_result_error_facet,
    is_result_error_named_facet,
    batch_limits,
    batch_push,
    list_repeat,
    list_range,
    stream_range,
    list_shuffle,
    record_view,
    path_is_dir,
    failure_errno,
    path_bytes,
    path_strip_prefix,
    path_starts_with,
    path_ends_with,
    test_eq,
    test_ne,
    test_ok,
    /// a = retry result slot, b = operands list [attempt, basis, cap, limit,
    /// next delay, selected], c = stop reason (0 success, 1 retrying,
    /// 2 exhausted, 3 nonmatching), d = schedule (0 listed, 1 backoff).
    retry_attempt,
    /// Text pattern plan in extra[c]; a is Bool or an optional capture record, b is the subject.
    text_pattern_test,
    text_pattern_capture,
};

/// A reduce-by fold. The `dynamic_` operations fold values whose type the
/// checker did not require to support the mode, because a Bool expression
/// selects the mode: the machine validates each value as it folds.
pub const ReduceOp = enum(u32) {
    sum,
    min,
    max,
    dynamic_sum,
    dynamic_min,
    dynamic_max,

    pub fn isSum(self: ReduceOp) bool {
        return self == .sum or self == .dynamic_sum;
    }

    pub fn isMaximum(self: ReduceOp) bool {
        return self == .max or self == .dynamic_max;
    }

    pub fn isDynamic(self: ReduceOp) bool {
        return @intFromEnum(self) >= @intFromEnum(ReduceOp.dynamic_sum);
    }
};

pub const call_observe_result: u32 = 0;
pub const unwrap_method_receiver: u32 = 1;
/// The fused get is in a real Result-returning function body: its
/// out-of-bounds error is observable through ordinary Result propagation.
/// Omitted defaults do not yet model their logical call boundary.
pub const list_get_try_result_body: u32 = 1;
pub const list_index_from_end: u32 = 0;
/// The unsigned argument check reports at the enclosing call's use site.
pub const constraint_caller_span: u32 = 0;
pub const stream_delegate_pull: u32 = 0;
/// str_parse_int.c accepts only unsigned decimal digits, as `Str.parse_int_decimal` does.
pub const parse_decimal: u32 = 0;
pub const parse_positive: u32 = 1;
pub const ErrorFacet = @import("types.zig").ErrorFacet;

/// scope_enter.c marks the frame's existing owner at function entry.
pub const frame_scope = 1;
/// scope_leave.b transfers resources in slot d without catching cleanup failure in it.
pub const scope_value = 1;
/// ret.b: the statements of a body ended. XSH looks for a stop signal there, and
/// not where a body gives a value.
pub const body_end = 1;
/// scope_leave.c: a `break`, `continue` or `return` leaves the scope. The value
/// of a `return` that can be an error is in slot d.
pub const scope_transfer = 1;
pub const scope_return = 2;

pub const RunFlags = packed struct(u32) {
    timeout: bool = false,
    accept: bool = false,
    stdin: Redirect = .none,
    stdout: Redirect = .none,
    stderr: Redirect = .none,
    cpumax: bool = false,
    /// Each overlay is a name operand and a value operand after the redirections.
    overlays: u8 = 0,
    redirect_order: u6 = 0,
    duplication: enum(u2) { none, stdin_from_stdin, stdout_from_stderr, invalid } = .none,
    /// On a program whose status is taken with `?`: its failure fails the script. On the first program
    /// of a pipeline, any program's failure does.
    propagates: bool = false,
    /// The command has a `?`, which raises the end of a canceled wait and leaves a deferred action.
    tried: bool = false,
    unused: u5 = 0,

    pub const Redirect = enum(u2) { none, file, append, bytes };
    pub const Stream = enum(u2) { none, stdin, stdout, stderr };

    pub fn redirectMode(self: RunFlags, stream: Stream) Redirect {
        return switch (stream) {
            .none => .none,
            .stdin => self.stdin,
            .stdout => self.stdout,
            .stderr => self.stderr,
        };
    }

    pub fn redirectStream(self: RunFlags, index: u2) Stream {
        const shift: u3 = @as(u3, index) * 2;
        return @enumFromInt(@as(u2, @truncate(self.redirect_order >> shift)));
    }

    /// How many operands follow the argv.
    pub fn trailing(self: RunFlags) usize {
        return @as(usize, @intFromBool(self.timeout)) + @intFromBool(self.accept) + @intFromBool(self.cpumax) + @intFromBool(self.stdin != .none) +
            @intFromBool(self.stdout != .none) + @intFromBool(self.stderr != .none) + 2 * @as(usize, self.overlays);
    }
};

pub const StatusTest = enum(u32) { condition, ok, exited, signaled, exited_with };

/// `env_get` operand `d`: `none` reads `Str`; these read `env.Path.NAME` and `env.PathList.NAME`.
pub const EnvRead = enum(u32) { path, path_list };

pub const SpawnOperandCheck = enum(u32) { accept, cpumax, word, argv_item, argv_target, argv_splice, command_splice };

/// What `run_capture` produces: a Status, stdout as Str or Bytes, or a
/// record of the status and both streams.
pub const TestScriptKind = enum(u32) { run_script, expect, run_xsh, run_xsht_trace };

pub const RunForm = enum(u32) { status, text, bytes, capture_text, capture_bytes };


/// When leaving a live stream cancels it, so that another pull fails: a loop,
/// a delegating `yield` or `.collect()` cancels one it leaves early, a
/// comprehension also one whose pull failed, a pipeline stage any.
pub const StreamReader = enum(u32) { loop, delegate, collect, comprehension, stage };

pub const ProcessCall = enum(u32) { pid, cancel, kill, kill_group, current_pid, signal, wait_timeout, wait, wait_any, wait_ready, command, argv, detached, group_id };

pub const process_signal_given: u32 = 1;
pub const process_grace_given: u32 = 2;

/// Failure destination for require_uint_schema. Propagating checks
/// carry both origin and propagation spans.
pub const MapKeyCheck = enum(u32) {
    fatal,
    result,
    recovery,
    fatal_call,
    proc_error,

    pub fn propagates(mode: MapKeyCheck) bool {
        return switch (mode) {
            .fatal, .fatal_call => false,
            .result, .recovery, .proc_error => true,
        };
    }
};

pub const SchemaCheck = enum(u32) {
    require = 0,
    type_pattern = 1,
    require_exact = 2,
    require_stripped = 3,
    lexical = 4,

    pub fn fromPolicy(policy: SchemaPolicy) SchemaCheck {
        return switch (policy) {
            .preserve => .require,
            .exact => .require_exact,
            .stripped => .require_stripped,
        };
    }

    pub fn unknownFields(self: SchemaCheck) SchemaPolicy {
        return switch (self) {
            .require, .type_pattern, .lexical => .preserve,
            .require_exact => .exact,
            .require_stripped => .stripped,
        };
    }
};
pub const schema_unwrapped: u32 = 0;
pub const schema_call_argument: u32 = 1;

pub const list_set_extend: u32 = 0;

/// `c` of a jump to the next instruction, where XSH looks for a stop signal: at
/// the end of a block that has no scope of its own, and in a list pipeline.
pub const block_end: u32 = 1;
/// `c` of the jump back in a comprehension, but over a range. XSH looks for no stop
/// signal there.
pub const comprehension_round: u32 = 2;

pub const Inst = struct {
    op: Op,
    checkpoint: bool = false,
    a: u32 = 0,
    b: u32 = 0,
    c: u32 = 0,
    d: u32 = none,
    /// Source span index, `none` when the instruction cannot fail.
    span: u32 = none,
};

pub const Range = struct {
    start: u32,
    len: u32,

    pub fn end(self: Range) u32 {
        return self.start + self.len;
    }
};

/// A `test` function is started only by the test runner, never by a call.
pub const FuncKind = enum { entry, pure, proc, stream, @"test" };

pub fn captureLessThan(names: []const []const u8, a: u32, b: u32) bool {
    return switch (std.mem.order(u8, names[a], names[b])) {
        .lt => true,
        .eq => a < b,
        .gt => false,
    };
}

pub const Function = struct {
    name: []const u8,
    kind: FuncKind,
    /// The first `params` slots hold the arguments.
    params: u32,
    ret: Type,
    explicit_plain_return: bool = false,
    slots: Range,
    code: Range,
    /// Into `Program.captures`: the globals the function may access, each
    /// of which must be initialized when it is called.
    captures: Range = .{ .start = 0, .len = 0 },
    /// How many of the last captures only an omitted argument's default reads.
    /// They may be uninitialized at the call; `load_global` checks them.
    late_captures: u32 = 0,
    /// Marks parameters that a verified entry prologue initializes if omitted.
    runtime_defaults: []const bool = &.{},
    /// The code, by its place in the function, that evaluates default arguments
    /// of functions with a plain return value. What fails there fails the call,
    /// and never becomes the Result of the function that holds the code.
    plain_defaults: []const Range = &.{},
    /// Into extra: the item slot followed by captured local slots shared with
    /// the caller by index. Only the par-map instruction invokes this function.
    worker_slots: ?Range = null,
    /// Into extra: call targets for the supported arities in ascending order.
    call_entrypoints: ?Range = null,
    parameter_type_names: []const ?[]const u8 = &.{},
    callable_names: []const []const u8 = &.{},
    callable_effects: ?u8 = null,
    /// Return type of the enclosing function, for worker propagation.
    worker_return: ?Type = null,
    worker_recovery: ?Type = null,
    worker_fatal: WorkerFatal = .none,
    /// Whether an item that fails gives its `Err`, and the others go on.
    worker_settles: bool = false,

    pub fn hasRuntimeDefault(self: Function, i: usize) bool {
        return i < self.runtime_defaults.len and self.runtime_defaults[i];
    }

    pub fn hasCallDefaults(self: Function) bool {
        return self.runtime_defaults.len != 0 and (self.kind == .pure or self.kind == .proc);
    }

    /// The captures that must be initialized before the body begins.
    pub fn requiredCaptures(self: Function, captures: []const u32) []const u32 {
        return captures[self.captures.start..][0 .. self.captures.len - self.late_captures];
    }

    pub fn propagatesFatally(self: Function, view: anytype) WorkerFatal {
        if (self.worker_slots != null) return self.worker_fatal;
        const result = view.desc(self.ret);
        if (result == .result or result == .typed_result) return .none;
        return switch (self.kind) {
            .pure => .pure,
            .proc => if (self.explicit_plain_return and self.ret != .unit) .proc else .none,
            else => .none,
        };
    }
};

/// The plain function around a `par-map` whose callback fails with a Result.
/// It has no Result to return, so the failure leaves it as a fatal error.
pub const WorkerFatal = enum { none, pure, proc };

/// Public entry-module exports used when this verified program is loaded as a
/// child module. Function types refer to this program's own type table.
pub const ModuleExport = struct {
    schemas: []const ModuleSchema = &.{},
    field_defaults: []const ModuleFieldDefault = &.{},
    name: []const u8,
    kind: enum { value, callable, unsupported },
    function: ?u32,
    value_type: ?Type = null,
    parameter_names: []const []const u8 = &.{},
    parameter_defaults: []const bool = &.{},
    /// One child function per default; `none` means there is no default.
    parameter_thunks: []const u32 = &.{},
    parameter_rest: []const bool = &.{},
    effects: ?u8 = null,
};

/// A checked contract's types belong to the parent program. The child
/// program's export signature is compared structurally at load time.
pub const ModuleContract = struct {
    exact: bool,
    methods: []const ModuleMethod,
    values: []const ModuleValue = &.{},

    /// One required, argumentless, pure signature to compare; never a
    /// contract that can actually be satisfied in this tranche.
    pub fn comparisonFamily(self: ModuleContract, view: types.View) ?types.ErrorFamily {
        if (self.exact or self.values.len != 0 or self.methods.len != 1) return null;
        const method = self.methods[0];
        if (method.kind != .pure or method.optional or method.let_type != null or
            method.params.len != 0 or method.parameter_names.len != 0 or
            method.parameter_defaults.len != 0 or method.parameter_rest.len != 0 or
            method.schemas.len != 0 or method.field_defaults.len != 0 or
            (method.effects orelse 0) != 0) return null;
        return view.moduleComparisonFamily(method.ret);
    }
};

pub const ModuleValue = struct {
    name: []const u8,
    ty: Type,
    optional: bool,
};

pub const ModuleMethod = struct {
    schemas: []const ModuleSchema = &.{},
    field_defaults: []const ModuleFieldDefault = &.{},
    name: []const u8,
    kind: FuncKind,
    params: []const Type,
    parameter_names: []const []const u8,
    parameter_defaults: []const bool,
    parameter_rest: []const bool,
    ret: Type,
    effects: ?u8,
    let_type: ?Type = null,
    /// The module may lack this export. Only `module_callable` may then read
    /// it, because it reports the missing one.
    optional: bool = false,
};

pub const ModuleSchema = struct {
    parameter: ?u32,
    origin: []const u8,
    name: []const u8,
    arguments: []const Type,

    pub fn matches(left: []const ModuleSchema, right: []const ModuleSchema) bool {
        if (left.len != right.len) return false;
        for (left, right) |a, b| {
            if (a.parameter != b.parameter or !std.mem.eql(u8, a.origin, b.origin) or
                !std.mem.eql(u8, a.name, b.name) or !std.mem.eql(Type, a.arguments, b.arguments)) return false;
        }
        return true;
    }

    pub fn valid(schemas: []const ModuleSchema, count: usize) bool {
        for (schemas) |schema| {
            if (schema.parameter) |index| if (index >= count) return false;
            if (schema.origin.len == 0 or schema.name.len == 0 or schema.arguments.len == 0) return false;
            for (schema.arguments) |arg| if (!arg.isScalar()) return false;
        }
        return true;
    }
};

pub const ModuleFieldDefault = struct {
    parameter: ?u32,
    name: []const u8,

    pub fn contains(fields: []const ModuleFieldDefault, wanted: ModuleFieldDefault) bool {
        for (fields) |item| {
            if (item.parameter == wanted.parameter and std.mem.eql(u8, item.name, wanted.name)) return true;
        }
        return false;
    }

    pub fn valid(fields: []const ModuleFieldDefault, table: types.View, params: []const Type, ret: Type) bool {
        for (fields, 0..) |item, i| {
            const ty = if (item.parameter) |index| if (index < params.len) params[index] else return false else ret;
            if (!table.valid(ty) or !table.isRecord(ty) or table.field(ty, item.name) == null or contains(fields[0..i], item)) return false;
        }
        return true;
    }
};

pub const Assertion = struct {
    /// The condition's source text, string pool index.
    text: u32,
    /// Message slot (Str), or `none`.
    message: u32,
    detail: AssertionDetail,
};

pub const AssertionOperands = struct { left: u32, right: u32 };

pub const AssertionDetail = union(enum) {
    condition,
    operands: AssertionOperands,
    reached: u32,
};

pub const CliForm = union(enum) {
    implicit,
    positional: []const u8,
    option: []const u8,

    pub fn text(self: CliForm) ?[]const u8 {
        return switch (self) {
            .implicit => null,
            .positional, .option => |value| value,
        };
    }
};

pub const CliParam = struct {
    name: []const u8,
    ty: Type,
    default_text: ?[]const u8,
    item: ?Type = null,
    rest: bool = false,
    form: CliForm = .implicit,
    minimum: ?i64 = null,
};

pub const CliEntry = struct {
    path: []const []const u8,
    params: Range,
    description: []const u8,
    name: ?[]const u8,
    help: ?[]const u8,
};

/// Absolute instruction ranges for the loops and operations implementing a
/// pipeline. Fused stages share a range but have distinct callback boundaries.
pub const TraceStage = struct {
    pub const Kind = enum {
        each, tee, map, where, flat_map, any, all, take, count, collect, sort_by, table_print, text_lines, batch, par_map,

        pub fn name(kind: Kind) []const u8 {
            return switch (kind) {
                .flat_map => "flat-map",
                .sort_by => "sort-by",
                .table_print => "table.print",
                .text_lines => "text.lines",
                .par_map => "par-map",
                else => @tagName(kind),
            };
        }
    };
    kind: Kind,
    start: u32,
    end: u32,
    span: u32,
    list: u32 = none,
    item: u32 = none,
    item_end: u32 = none,
    /// The slot that counts the items the pipeline has read, for the stages that
    /// name the item a runtime error came from.
    index: u32 = none,
    producer: u32 = none,
    collect_after: bool = false,
};

pub const Program = struct {
    trace_stages: []const TraceStage = &.{},
    exports: []const ModuleExport = &.{},
    module_contracts: []const ModuleContract = &.{},
    /// Discovery-indexed, complete only for comparison-relevant programs.
    /// Cache admission must authenticate these rows against a fresh graph.
    module_origins: []const ModuleOrigin = &.{},
    cli: ?[]const CliParam = null,
    cli_entries: []const CliEntry = &.{},
    cli_description: []const u8 = "",
    cli_name: ?[]const u8 = null,
    cli_help: ?[]const u8 = null,
    /// Descriptors by type index; `verify` checks the table is well formed.
    types: []const types.Desc,
    functions: []const Function,
    code: []const Inst,
    slot_types: []const Type,
    global_types: []const Type,
    /// One per global: the name a failed read reports.
    global_names: []const []const u8,
    ints: []const i64,
    strings: []const []const u8,
    extra: []const u32,
    captures: []const u32,
    spans: []const Span,
    assertions: []const Assertion,

    pub fn comparisonExport(self: Program, exported: ModuleExport) ?types.ErrorFamily {
        const index = exported.function orelse return null;
        if (exported.kind != .callable or exported.value_type != null or index == 0 or index >= self.functions.len) return null;
        const f = self.functions[index];
        if (f.kind != .pure or f.params != 0 or f.worker_slots != null or
            exported.parameter_names.len != 0 or exported.parameter_defaults.len != 0 or
            exported.parameter_thunks.len != 0 or exported.parameter_rest.len != 0 or
            exported.schemas.len != 0 or exported.field_defaults.len != 0 or
            (exported.effects orelse 0) != 0) return null;
        return (types.View{ .descs = self.types }).moduleComparisonFamily(f.ret);
    }

    /// Derived from the signature, never from a cached flag or the presence
    /// of the map itself. Safe to inspect after bounded wire decoding.
    pub fn requiresModuleOrigins(self: Program) bool {
        const view: types.View = .{ .descs = self.types };
        for (self.module_contracts) |contract| if (contract.comparisonFamily(view) != null) return true;
        for (self.exports) |exported| if (self.comparisonExport(exported) != null) return true;
        return false;
    }

    /// Whether the callback a parallel stage runs reports trace events of its own.
    pub fn callbackHasEvents(self: Program, function: u32) bool {
        const code = self.functions[function].code;
        for (self.code[code.start..code.end()]) |inst| switch (inst.op) {
            .call, .closed_call, .pure_call, .proc_call, .cli_call, .host_call, .run, .par_map, .result_propagate => return true,
            else => {},
        };
        return for (self.trace_stages) |stage| {
            if (stage.start >= code.start and stage.start < code.end()) break true;
        } else false;
    }
};

pub fn escapesWorker(inst: Inst) bool {
    return switch (inst.op) {
        .observer_propagate, .stream_propagate, .halt => true,
        else => false,
    };
}

pub fn isTerminator(op: Op) bool {
    return switch (op) {
        .jump, .ret, .exit, .halt, .assert, .test_stop, .defer_end => true,
        else => false,
    };
}
