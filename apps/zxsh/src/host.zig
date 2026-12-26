//! One signature table describes standard-library operations to the checker,
//! lowering, verifier and evaluator.
const std = @import("std");
const types = @import("types.zig");
const host_net = @import("host_net.zig");
const ast = @import("ast.zig");
const fs_root_contract = @import("fs_root_contract.zig");
const archive_codec = @import("archive_codec.zig");
const archive_list = @import("archive_list.zig");
const archive_extract = @import("archive_extract.zig");
const host_ssh = @import("host_ssh.zig");
const host_http = @import("host_http.zig");
const linux_net_constants = @import("linux_net_constants.zig");
const host_mime = @import("host_mime.zig");

pub const Call = enum(u32) {
    fs_stat,
    fs_lock,
    fs_unlock,
    fs_open_file,
    fs_set_range,
    fs_range_blocked,
    file_close,
    file_read_at,
    file_write_at,
    file_size,
    file_identity,
    file_resize,
    file_sync,
    file_sync_data,
    fs_rewrite_locked,
    fs_tempdir,
    root_close,
    root_path,
    root_exists,
    root_open_root,
    root_read_text,
    root_write,
    fs_link,
    fs_mkfifo,
    fs_install,
    fs_xattr_list,
    fs_xattr_get,
    fs_xattr_set,
    fs_xattr_remove,
    fs_access,
    fs_sync_path,
    fs_rename_exchange,
    fs_rename_noreplace,
    fs_path_limits,
    fs_tempdir_in,
    fs_mknod,
    fs_makedev,
    fs_dev_major,
    fs_dev_minor,
    fs_data_ranges,
    fs_set_owner,
    fs_gitroot,
    fs_copy_tree,
    fs_statvfs,
    fs_filesystem_stats,
    fs_fsync,
    fs_executable,
    fs_group_executable,
    fs_other_executable,
    fs_owner_executable,
    fs_setgid,
    fs_setuid,
    fs_sticky,
    fs_world_writable,
    fs_root_install_file,
    fs_root_install_file_sha256,
    fs_sync,
    fs_chown,
    fs_chgrp,
    fs_copy_file,
    fs_tempfile,
    fs_temp_sibling,
    fs_mounts,
    fs_mount_for,
    path_parse_bytes,
    path_absolute,
    path_metadata,
    path_kind,
    path_write_new,
    /// `write_atomic` with a `durability:`; without one it is an instruction.
    path_write_atomic,
    path_resolve_lenient,
    path_du,
    path_is_file,
    path_executable,
    path_is_symlink,
    path_readlink,
    path_symlink,
    path_chmod,
    path_remove,
    path_rename,
    path_truncate,
    path_copy,
    path_remove_dir,
    path_unlink,
    path_touch,
    path_write_lines,
    path_relative_to,
    path_components,
    root_read_bytes,
    root_read_chunks,
    root_mkdir,
    root_symlink,
    root_readlink,
    root_chmod,
    root_remove,
    root_rename,
    root_stat,
    root_read_regular,
    root_write_atomic,
    root_children,
    root_filesystem_stats,
    root_fsync,
    root_syncfs,
    root_tempdir,
    path_hardlink,
    path_glob,
    path_rglob,
    bytes_compare,
    crypto_ed25519_verify,
    crypto_hmac_sha256,
    crypto_hmac_sha256_verify,
    crypto_pbkdf2_hmac_sha256,
    random_secure_bytes,
    bytes_strings,
    float_sqrt,
    float_asin,
    float_acos,
    float_atan,
    unix_open_fd,
    unix_fd_stat,
    unix_close_fd,
    unix_read_fd,
    unix_write_fd,
    unix_write_all_fd,
    unix_seek_fd,
    unix_fd_info,
    unix_redirect_fd,
    bytes_read_at,
    bytes_squeeze,
    io_stdin_read,
    env_entries,
    process_which,
    system_uname,
    applet_current_exe,
    unix_exec,
    unix_poll_fds,
    unix_connect_stream,
    unix_listen_stream,
    unix_accept_stream,
    unix_signal_setup,
    unix_take_signals,
    unix_notify_close,
    unix_spawn_process_group,
    unix_spawn_process_group_log,
    unix_spawn_logged_process_group,
    unix_kill_process_group,
    unix_reap_child_events,
    unix_pid1_setup,
    unix_wait_pid1_event,
    unix_shutdown_process_groups,
    unix_spawn_with_tty,
    unix_notify_ready,
    unix_kill_all,
    unix_daemon_start,
    unix_exec_env,
    unix_dup_fd,
    unix_poll_fd,
    unix_isatty,
    unix_tty,
    unix_tty_attrs,
    io_flush_stderr,
    regex_replace,
    system_long_double_precision,
    bytes_chunks,
    bytes_repeat,
    bytes_decode_lossy,
    bytes_hex,
    bytes_lower,
    bytes_zero,
    bytes_base32,
    bytes_dump,
    bytes_unpack_float,
    float_abs,
    float_floor,
    float_log,
    float_ln,
    float_exp,
    float_sin,
    float_cos,
    float_tan,
    process_signal_action,
    process_set_signal_action,
    regex_find_bytes,
    regex_compile,
    regex_find,
    regex_captures_bytes,
    regex_captures_host_bytes,
    time_format,
    time_monotonic,
    fs_children,
    process_argv_words,
    path_ext,
    path_with_ext,
    fs_files,
    fs_walk,
    fs_discover,
    fs_scan,
    fs_remove_scanned,
    tree_nodes,
    tree_children,
    tree_ancestors,
    tree_removal,
    tree_summary,
    fs_tree_is_stale,
    fs_dirs,
    fs_lock_identity,
    fs_install_as,
    fs_remove_manifest,
    fs_user_root,
    fs_project_root,
    status_signal_number,
    status_usage,
    env_bool,
    dns_lookup,
    dns_resolve_host,
    dns_reverse,
    dns_nameservers,
    compression_transform,
    compression_gzip_name,
    archive_compress,
    archive_decompress,
    archive_decompress_bytes,
    bytes_write_at,
    archive_list,
    archive_create,
    archive_extract,
    root_extract,
    net_validate_root_bundle,
    fs_set_times,
    time_to_calendar,
    time_to_calendar_ms,
    time_seconds,
    time_measure,
    ssh_connect,
    ssh_connect_all,
    ssh_info,
    ssh_close,
    ssh_certainty,
    ssh_exec,
    net_request,
    net_download,
    net_upload,
    test_mock,
    test_calls,
    net_start,
    net_job_wait,
    net_listen,
    net_connect,
    net_wait_ready,
    net_parse_request_head,
    net_open,
    http_status,
    http_reason,
    http_headers,
    http_url,
    http_effective_url,
    http_redirect_count,
    http_read,
    http_close,
    tcp_host,
    tcp_port,
    tcp_local_host,
    tcp_local_port,
    tcp_peer_host,
    tcp_peer_port,
    net_udp_bind,
    udp_host,
    udp_port,
    udp_send_to,
    udp_recv_from,
    udp_close,
    tcp_accept,
    tcp_tls_accept,
    tcp_tls_connect,
    tcp_alpn,
    tcp_recv,
    tcp_send,
    tcp_send_some,
    tcp_shutdown,
    tcp_listener_close,
    tcp_connection_close,
    net_job_cancel,
    net_request_many,
    net_download_many,
    net_pool,
    net_close_pool,
    net_close_all_pools,
    time_from_calendar,
    io_stdin_text,
    io_stdin_line,
    float_round,
    float_format,
    str_words,
    str_close_matches,
    str_repeat,
    str_trim_end,
    str_nfc,
    str_nfd,
    str_nfkc,
    str_nfkd,
    str_remove_combining,
    str_ord,
    str_base64_decode,
    str_base32_decode,
    user_current,
    user_add,
    user_lookup,
    user_by_uid,
    user_groups,
    group_current,
    group_add,
    group_lookup,
    group_by_gid,
    unix_id,
    applet_current_euid,
    applet_test_host,
    applet_hash_password,
    applet_verify_password,
    applet_login_session,
    applet_su_session,
    applet_sulogin_session,
    fs_umask,
    linux_file_attrs,
    linux_set_file_attrs,
    linux_file_version,
    linux_set_file_version,
    linux_file_project,
    linux_set_file_project,
    linux_partition_table,
    linux_write_partition_table,
    linux_posix_semaphore_value,
    linux_posix_message_queue_messages,
    linux_system_v_semaphore_element,
    linux_sample,
    linux_open_files,
    linux_chroot,
    linux_run_in_namespaces,
    linux_run_confined,
    linux_namespaces,
    linux_privileges,
    linux_storage_candidates,
    linux_block_signatures,
    linux_wipe_block_signatures,
    linux_umount,
    linux_blockdev_info,
    linux_blockdev_set_read_only,
    linux_blockdev_flush,
    linux_blockdev_reread_partition_table,
    linux_fstrim,
    linux_fsfreeze,
    linux_set_capabilities,
    linux_drop_bounding_capability,
    linux_set_ambient_capability,
    linux_set_securebits,
    linux_set_no_new_privs,
    linux_set_keep_capabilities,
    linux_set_parent_death_signal,
    linux_set_ptracer,
    linux_write_device,
    linux_read_device,
    linux_uevent_stream,
    linux_mount,
    linux_mount_all,
    linux_umount_all,
    linux_swapon_all,
    linux_swapoff_all,
    linux_block_devices,
    linux_sysctl_load_dirs,
    linux_rfkill_list,
    linux_rfkill_block,
    linux_rfkill_unblock,
    linux_loop_attach,
    linux_loop_detach,
    linux_loop_list,
    linux_mkswap,
    linux_swapon,
    linux_swapoff,
    linux_blkid,
    linux_fsck,
    linux_sg_io,
    linux_sg_io_command,
    linux_ata_identify,
    linux_ata_smart_read_data,
    linux_ata_smart_read_thresholds,
    linux_ata_smart_read_log,
    linux_ata_smart_status,
    linux_ata_smart_enable,
    linux_ata_smart_disable,
    linux_ata_smart_start_self_test,
    linux_nvme_namespace_id,
    linux_nvme_admin,
    linux_nvme_admin_command,
    linux_nvme_identify_controller,
    linux_nvme_identify_namespace,
    linux_nvme_log_page,
    linux_nvme_get_feature,
    linux_nvme_set_feature,
    linux_recvfrom,
    linux_getpeername,
    linux_setsockopt_int,
    linux_getsockopt_int,
    linux_setsockopt_bytes,
    linux_getsockopt_bytes,
    linux_set_socket_timeout,
    linux_netlink_open,
    linux_netlink_request,
    linux_netlink_route_request,
    linux_genl_family_id,
    linux_ioctl,
    linux_link_up,
    linux_link_down,
    linux_set_ipv4_address,
    linux_flush_ipv4_addresses,
    linux_add_default_ipv4_route,
    linux_del_default_ipv4_route,
    linux_network_dump,
    linux_net_constants,
    linux_socket,
    linux_bind,
    linux_listen,
    linux_connect,
    linux_sendto,
    linux_shutdown,
    linux_getsockname,
    linux_accept,
    bytes_pack_le,
    bytes_pack_be,
    bytes_unpack_le,
    bytes_pack_signed,
    bytes_unpack_signed,
    bytes_pack_float,
    bytes_repeat_prefix_count,
    bytes_human,
    bytes_zero_at,
    bytes_resize,
    bytes_copy,
    bytes_copy_file,
    hash_md5,
    hash_sha1,
    hash_sha256,
    hash_sha512,
    hash_md5_file,
    hash_sha1_file,
    hash_sha256_file,
    hash_sha512_file,
    bytes_md5,
    bytes_sha1,
    bytes_sha256,
    bytes_sha512,
    digest_hex,
    digest_base64,
    hash_crc32,
    hash_crc32c,
    hash_digest_file,
    hash_digest_stdin,
    /// Lowered to a loop over the stream; never a `host_call` instruction.
    hash_digest_stream,
    hash_checksum,
    hash_checksum_stdin,
    hash_parse_check_line,
    hash_verify_md5,
    hash_verify_sha1,
    hash_verify_sha256,
    hash_verify_sha512,
    system_hostname,
    system_memory,
    system_os_release,
    system_execution_units,
    cpu_count,
    time_boottime,
    time_clock_resolution,
    time_duration_compact,
    tui_reset,
    tui_bold,
    tui_dim,
    tui_red,
    tui_green,
    tui_yellow,
    tui_blue,
    tui_magenta,
    tui_cyan,
    tui_white,
    tui_gray,
    tui_clear,
    tui_home,
    tui_erase_line,
    tui_hide_cursor,
    tui_show_cursor,
    tui_left_pad,
    tui_right_pad,
    tui_read_secret,
    tui_safe_single_line,
    tui_cell_width,
    tui_cell_clip,
    tui_cell_slice,
    tui_cell_left_pad,
    tui_cell_right_pad,
    process_signals,
    process_group_id,
    process_set_group_id,
    process_session_id,
    process_new_session,
    process_with_credentials,
    fs_root_command,
    process_spawn_duplex,
    duplex_write_stdin,
    duplex_close_stdin,
    duplex_read_stdout,
    duplex_read_stderr,
    duplex_read_stdout_line,
    process_capture,
    process_spawn,
    process_priority,
    process_set_priority,
    process_nice,
    io_write_stderr_bytes,
    system_locale_numeric_info,
    system_locale_time_info,
    system_parse_long_double,
    system_format_long_double,
    process_rlimit,
    process_rlimits,
    process_set_rlimit,
    process_list,
    process_threads,
    process_stats,
    process_port,
    process_ports,
    process_affinity,
    process_set_affinity,
    process_scheduler,
    process_set_scheduler,
    process_scheduler_priorities,
    process_io_priority,
    process_set_io_priority,
    env_list,
    env_path,
    env_path_entries,
    env_path_list,
    cli_tokens,
    cli_usage,
    utils_cache,
    test_linux_fake,
    test_unix_fake,
    linux_root_device,
    linux_meminfo,
    linux_modules,
    linux_dmesg,
    linux_is_mountpoint,
    linux_disk_usage,
    linux_sysctl_get,
    linux_sysctl_set,
    linux_kill_all,
    linux_mknod,
    linux_insmod,
    linux_rmmod,
    linux_pivot_root,
    linux_switch_root,
    linux_hwclock,
    linux_set_hwclock,
    linux_set_system_clock,
    linux_modinfo,
    linux_module_plan,
    linux_modprobe,
    linux_depmod,
    linux_halt,
    linux_poweroff,
    linux_reboot,
    unix_cpu_features,
    unix_fadvise,
    unix_load_average,
    unix_uptime_seconds,
    unix_read_utmp,
    unix_set_hostname,
    unix_set_uid,
    unix_set_gid,
    unix_set_groups,
    unix_set_resuid,
    unix_set_resgid,
    unix_set_credentials,
    unix_duplicate_fd,
    unix_set_fd_flags,
    unix_open_pty,
    unix_window_size,
    unix_set_window_size,
    unix_ttyname,
    unix_controlling_tty,
    unix_foreground_group,
    unix_set_foreground_group,
    unix_tty_session,
    unix_tty_table,
    unix_tty_mode,
    unix_set_tty_attrs,
    json_read,
    json_declared_keys,
    json_encode,
    json_write,
    json_encode_lines,
    json_write_lines,
    shlex_quote,
    shlex_split,
    shlex_join,
    mime_lookup_ext,
    mime_lookup_path,
    mime_parse,
    elf_inspect,
    diff_unified,
    patch_apply,
    toml_declared_keys,
    toml_decode,
    toml_encode,
    toml_read,
    toml_write,
    yaml_compose,
    yaml_source,
    yaml_decode,
    yaml_encode,
    yaml_read,
    yaml_write,
    ini_decode,
    ini_encode,
    ini_read,
    ini_write,
    csv_decode,
    csv_encode,
    csv_read,
    csv_write,
    codec_decode,
    codec_decode_as,
    codec_decode_bytes,
    codec_decode_all,
    codec_decode_all_bytes,
    codec_read_all,
    codec_encode,
    codec_encode_bytes,
    codec_read_as,
    codec_encode_all,
    codec_encode_all_bytes,
    codec_read,
    codec_write,
    codec_formats,
    syntax_inspect,
    bytes_split,
    time_format_ms,
    process_parent_pid,
    path_ext_or,
    str_percent_decode,

    pub fn signature(call: Call) Signature {
        return signatures.get(call);
    }

    pub fn traceApi(call: Call) []const u8 {
        const ids = comptime blk: {
            @setEvalBranchQuota(100000);
            var table: std.EnumArray(Call, []const u8) = undefined;
            for (std.enums.values(Call)) |tag| {
                const sig = tag.signature();
                const prefix = if (sig.owner.receiver() != null) "method." else "module.";
                table.set(tag, prefix ++ sig.module ++ "." ++ sig.name);
            }
            break :blk table;
        };
        return ids.get(call);
    }
};

pub const Arg = enum {
    path,
    rel_path,
    int,
    float,
    bool,
    bytes,
    str,
    regex,
    str_list,
    command,
    poll_entries,
    optional_duration,
    exec_environment,
    optional_str,
    process_word,
    process_status,
    fs_root,
    fs_lock,
    fs_file,
    process_handle,
    fs_tree,
    text_or_bytes,
    storage_data,
    confinement_list,
    duration,
    optional_path,
    optional_int,
    optional_uint,
    archive_compression,
    archive_collision,
    archive_source,
    byte_stream,
    fs_durability,
    fs_range_mode,
    net_shutdown,
    net_tls_version,
    archive_format,
    path_list,
    uint,
    archive_links,
    archive_special,
    archive_modes,
    archive_ownership,
    record,
    ssh_session,
    ssh_error,
    test_context,
    any,
    net_job,
    tcp_listener,
    tcp_connection,
    udp_socket,
    http_stream,
    tcp_listeners,
    tcp_connections,
    socket_address,
    optional_socket_address,
    user_record,
    group_record,
    digest,
    int_list,
    uint_list,
    json_value,
    json_list,
    declared_path,
    any_list,

    pub fn enumeration(arg: Arg) ?Enumeration {
        return switch (arg) {
            .fs_durability => fs_durability,
            .fs_range_mode => fs_range_mode,
            .net_shutdown => net_shutdown,
            .net_tls_version => net_tls_version,
            .archive_format => archive_format,
            .archive_compression => archive_compression,
            .archive_collision => archive_collision,
            .archive_links => archive_links,
            .archive_special => archive_special,
            .archive_modes => archive_modes,
            .archive_ownership => archive_ownership,
            else => null,
        };
    }

    pub fn scalar(arg: Arg) ?types.Type {
        return switch (arg) {
            .path => .path,
            .rel_path => .rel_path,
            .int => .int,
            .float => .float,
            .bool => .bool,
            .bytes => .bytes,
            .str => .str,
            .regex => .regex,
            .command => .command,
            .fs_root => .fs_root,
            .fs_lock => .fs_lock,
            .fs_file => .fs_file,
            .process_handle => .process_handle,
            .fs_tree => .fs_tree,
            .process_status => .process_status,
            .duration => .duration,
            .ssh_session => .ssh_session,
            .any => .any,
            .net_job => .net_job,
            .tcp_listener => .tcp_listener,
            .tcp_connection => .tcp_connection,
            .udp_socket => .udp_socket,
            .http_stream => .http_stream,
            .poll_entries, .optional_duration, .str_list, .exec_environment, .optional_str, .text_or_bytes, .storage_data, .confinement_list, .process_word, .optional_path, .optional_int, .optional_uint, .archive_compression, .archive_collision, .archive_source, .byte_stream, .fs_durability, .fs_range_mode, .net_shutdown, .net_tls_version, .tcp_listeners, .tcp_connections, .archive_format, .path_list, .record, .ssh_error, .test_context, .archive_links, .archive_special, .archive_modes, .archive_ownership, .socket_address, .optional_socket_address, .user_record, .group_record, .int_list, .uint_list => null,
            .uint => .uint,
            .digest => .digest,
            .json_value => .any,
            .any_list, .json_list, .declared_path => null,
        };
    }

    /// The type the checker wants for an argument.
    pub fn wanted(arg: Arg, table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
        return switch (arg) {
            .storage_data => table.@"union"(arena, &.{ .int, .uint, .bytes }),
            .confinement_list => .poison,
            .poll_entries => outputType(.poll_entries, table, arena),
            .optional_duration => table.optional(arena, .duration),
            .optional_int => table.optional(arena, .int),
            .optional_uint => table.optional(arena, .uint),
            .archive_compression => archive_codec.compressionType(table, arena),
            .archive_collision => archive_codec.collisionType(table, arena),
            .fs_durability => table.enumeration(arena, std.math.maxInt(u32), fs_durability.name, fs_durability.variants, null),
            .fs_range_mode => table.enumeration(arena, std.math.maxInt(u32), fs_range_mode.name, fs_range_mode.variants, null),
            .net_shutdown => table.enumeration(arena, std.math.maxInt(u32), net_shutdown.name, net_shutdown.variants, null),
            .net_tls_version => table.enumeration(arena, std.math.maxInt(u32), net_tls_version.name, net_tls_version.variants, null),
            .tcp_listeners => table.list(arena, .tcp_listener),
            .tcp_connections => table.list(arena, .tcp_connection),
            .archive_format => archive_codec.formatType(table, arena),
            .archive_links => archive_extract.policyType(table, arena, archive_extract.Links),
            .archive_special => archive_extract.policyType(table, arena, archive_extract.Special),
            .archive_modes => archive_extract.policyType(table, arena, archive_extract.Modes),
            .archive_ownership => archive_extract.policyType(table, arena, archive_extract.Ownership),
            .test_context => shapeType(&test_context_fields, table, arena),
            .socket_address, .optional_socket_address => .any,
            .user_record => shapeType(&user_record_fields, table, arena),
            .group_record => shapeType(&group_record_fields, table, arena),
            .int_list => table.list(arena, .int),
            .uint_list => table.list(arena, .uint),
            .any_list, .json_list => table.list(arena, .any),
            .declared_path => table.list(arena, try table.@"union"(arena, &.{ .str, .int })),
            .record => .erased_record,
            else => arg.scalar().?,
        };
    }

    pub fn matches(arg: Arg, view: anytype, ty: types.Type) bool {
        const desc = view.desc(ty);
        return switch (arg) {
            .process_word => view.isArgvWord(ty),
            .str_list => view.isList(ty) and view.item(ty) == .str,
            .declared_path => blk: {
                if (!view.isList(ty)) break :blk false;
                const item = view.item(ty);
                if (item == .str or item == .int) break :blk true;
                const step = view.desc(item);
                if (step != .@"union") break :blk false;
                for (step.@"union") |member| if (member != .str and member != .int) break :blk false;
                break :blk true;
            },
            .exec_environment => desc == .map and desc.map.key == .str and (desc.map.value == .str or desc.map.value == .bytes),
            .optional_str => ty == .null or view.present(ty) == .str,
            .optional_path => ty == .null or view.present(ty) == .path,
            .text_or_bytes => ty == .str or ty == .bytes,
            .storage_data => switch (desc) {
                .@"union" => |members| blk: {
                    for (members) |member| {
                        if (member != .uint and member != .int and member != .bytes) break :blk false;
                    }
                    break :blk true;
                },
                else => ty == .uint or ty == .int or ty == .bytes,
            },
            .poll_entries => desc == .list and matchesShape(&poll_fields, view, desc.list),
            .optional_duration => ty == .null or view.present(ty) == .duration,
            .optional_int => ty == .null or view.present(ty) == .int or view.present(ty) == .uint,
            .optional_uint => ty == .null or ty == .int or ty == .uint or (view.isOptional(ty) and (view.present(ty) == .uint or view.present(ty) == .int)),
            .uint => ty == .uint or ty == .int,
            .int => ty == .int or ty == .uint,
            .tcp_listeners => view.isList(ty) and view.item(ty) == .tcp_listener,
            .tcp_connections => view.isList(ty) and view.item(ty) == .tcp_connection,
            .fs_durability, .fs_range_mode, .net_shutdown, .net_tls_version, .archive_format, .archive_compression, .archive_collision, .archive_links, .archive_special, .archive_modes, .archive_ownership => {
                const expected = arg.enumeration().?;
                return types.matchesHostEnum(desc, expected.name, expected.variants);
            },
            .archive_source => ty == .path or ty == .bytes or (desc == .stream and desc.stream == .bytes),
            .byte_stream => desc == .stream and desc.stream == .bytes,
            .path_list => view.isList(ty) and view.item(ty) == .path,
            .record => ty == .erased_record or view.isRecord(ty),
            .ssh_error => desc == .error_family and host_ssh.isFamily(desc.error_family),
            .test_context => matchesShape(&test_context_fields, view, ty),
            .socket_address => ty == .any or ty == .bytes or ty == .erased_record or view.isRecord(ty),
            .optional_socket_address => ty == .any or ty == .null or ty == .bytes or ty == .erased_record or view.isRecord(ty) or (view.isOptional(ty) and (view.present(ty) == .bytes or view.present(ty) == .erased_record or view.isRecord(view.present(ty)))),
            .user_record => matchesShape(&user_record_fields, view, ty),
            .group_record => matchesShape(&group_record_fields, view, ty),
            .confinement_list => blk: {
                if (!view.isList(ty)) break :blk false;
                const item = view.item(ty);
                if (item == .path or item == .fs_root) break :blk true;
                const item_desc = view.desc(item);
                if (item_desc != .@"union") break :blk false;
                for (item_desc.@"union") |member| {
                    if (member != .path and member != .fs_root) break :blk false;
                }
                break :blk true;
            },
            .int_list => view.isList(ty) and view.item(ty) == .int,
            .uint_list => view.isList(ty) and view.item(ty) == .uint,
            .any_list => view.isList(ty) and view.item(ty) == .any,
            .json_list => view.isList(ty) and view.isJsonCompatible(ty),
            .json_value => view.isJsonCompatible(ty),
            .any => true,
            else => ty == arg.scalar().?,
        };
    }
};

/// A standard-library enum: its qualified name and variants in declaration
/// order, which is the order of their runtime ordinals.
pub const Enumeration = struct { name: []const u8, variants: []const []const u8 };

pub const Durability = enum { Barrier, Full };
pub const fs_durability: Enumeration = .{ .name = "fs.Durability", .variants = std.meta.fieldNames(Durability) };
pub const RangeMode = enum { Shared, Exclusive, Unlocked };
pub const fs_range_mode: Enumeration = .{ .name = "fs.RangeMode", .variants = std.meta.fieldNames(RangeMode) };
pub const net_shutdown: Enumeration = .{ .name = "net.Shutdown", .variants = std.meta.fieldNames(host_net.Shutdown) };
pub const net_tls_version: Enumeration = .{ .name = "net.TlsVersion", .variants = std.meta.fieldNames(host_net.TlsVersion) };
pub const archive_format: Enumeration = .{ .name = archive_codec.format_name, .variants = &archive_codec.format_variants };
pub const archive_compression: Enumeration = .{ .name = archive_codec.compression_name, .variants = std.meta.fieldNames(archive_codec.Compression) };
pub const archive_collision: Enumeration = .{ .name = archive_codec.collision_name, .variants = std.meta.fieldNames(archive_codec.Collision) };
pub const archive_links: Enumeration = .{ .name = archive_extract.links_name, .variants = std.meta.fieldNames(archive_extract.Links) };
pub const archive_special: Enumeration = .{ .name = archive_extract.special_name, .variants = std.meta.fieldNames(archive_extract.Special) };
pub const archive_modes: Enumeration = .{ .name = archive_extract.modes_name, .variants = std.meta.fieldNames(archive_extract.Modes) };
pub const archive_ownership: Enumeration = .{ .name = archive_extract.ownership_name, .variants = std.meta.fieldNames(archive_extract.Ownership) };

/// The enum a type annotation `module.Name` names.
pub fn namedEnumeration(module: []const u8, name: []const u8) ?Enumeration {
    for ([_]Enumeration{ fs_durability, fs_range_mode, net_shutdown, net_tls_version, archive_format, archive_compression, archive_collision, archive_links, archive_special, archive_modes, archive_ownership }) |candidate| {
        const dot = std.mem.indexOfScalar(u8, candidate.name, '.').?;
        if (std.mem.eql(u8, candidate.name[0..dot], module) and std.mem.eql(u8, candidate.name[dot + 1 ..], name)) return candidate;
    }
    return null;
}

pub const Param = struct {
    name: []const u8,
    arg: Arg,
    optional: bool = false,
    /// The argument must be written with its name.
    labeled: bool = false,
};

const codec_sequence = @import("host_codec_sequence.zig");

pub const Output = enum { unit, int, float, bool, path, bytes, str, duration, command, measured_command, process_captured, process_handle, optional_bytes, str_list, bytes_list, byte_stream, fs_root, fs_lock, fs_file, stat, regular_file, root_children, root_filesystem_stats, metadata, fd_status, tty_attrs, env_entries, uname, path_limits, data_ranges, copy_tree, removed_manifest, file_identity, copy_file, temp_file, mount, mounts, statvfs, filesystem_stats, regex_matches, directory_entries, found_entries, fs_tree, tree_nodes, tree_removal, tree_summary, tree_removed, dns_records, dns_hosts, optional_path, optional_str, optional_int, archive_entries, ssh_session, ssh_sessions, ssh_info, ssh_certainty, ssh_exec, net_response, net_transfer, test_calls, calendar, net_job, tcp_listener, tcp_connection, udp_socket, udp_received, http_stream, net_headers, net_ready, net_request_head, net_responses, net_transfers, net_pool, regex, regex_found, regex_captures, user_record, group_record, unix_id, int_list, path_list, bytes_comparison, process_status, linux_file_attrs, linux_partition_table, linux_semaphore_element, linux_sample, linux_open_files, linux_namespaces, linux_privileges, uint, linux_storage_candidates, linux_block_signatures, linux_blockdev_info, linux_uevent_stream, linux_block_devices, linux_rfkill_list, linux_loop_list, linux_blkid, linux_fsck, linux_sg_io, linux_ata_result, linux_ata_smart_status, linux_nvme_command, linux_received_message, linux_netlink_messages, linux_netlink_ack, linux_network_dump, linux_net_constants, linux_socket_address, linux_accepted_socket, bytes_copy, digest, hash_checksum, checksum_line, system_memory, system_os_release, system_execution_units, signals, process_spawned, locale_numeric, locale_time, long_double_parsed, long_double_formatted, rlimit, rlimits, process_list, process_threads, process_stats, process_ports, process_scheduler, process_scheduler_range, process_io_priority, env_list, env_path_entries, cli_tokens, linux_meminfo, linux_modules, linux_dmesg, linux_disk_usage, linux_modinfo, linux_module_plan, unix_load_average, unix_utmp_records, poll_entries, unix_child, unix_logged, unix_child_events, unix_pid1_event, unix_pid1_shutdown, unix_kill_all, child_usage, optional_status, unix_pty, unix_window_size, unix_tty_table, any, elf_info, mime_info, mime_parse, yaml_documents, yaml_source_documents, diff_result, patch_result, record, codec_formats, syntax_snapshot, codec_sequence };

/// Where a call is written: `module.name(...)`, `Path.name(...)`, or as a
/// method of a Path value, which is then the first operand.
pub const Owner = enum {
    module,
    path_type,
    path_method,
    root_method,
    file_method,
    tree_method,
    process_handle_method,
    regex_method,
    bytes_method,
    float_method,
    str_method,
    status_method,
    net_job_method,
    tcp_listener_method,
    tcp_connection_method,
    udp_socket_method,
    http_stream_method,
    digest_method,

    pub fn receiver(owner: Owner) ?Arg {
        return switch (owner) {
            .module, .path_type => null,
            .path_method => .path,
            .root_method => .fs_root,
            .file_method => .fs_file,
            .tree_method => .fs_tree,
            .process_handle_method => .process_handle,
            .regex_method => .regex,
            .bytes_method => .bytes,
            .float_method => .float,
            .str_method => .str,
            .status_method => .process_status,
            .net_job_method => .net_job,
            .tcp_listener_method => .tcp_listener,
            .tcp_connection_method => .tcp_connection,
            .udp_socket_method => .udp_socket,
            .http_stream_method => .http_stream,
            .digest_method => .digest,
        };
    }
};

/// The error family of a fallible call's `Result`; `untyped` is a plain `Result[T]`.
pub const Failure = enum {
    untyped,
    network,
    archive,
    ssh,
    process,
    codec,

    pub fn resultType(failure: Failure, payload: types.Type, table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
        return switch (failure) {
            .untyped => table.result(arena, payload),
            .network => table.typedResult(arena, payload, try host_net.family(table, arena)),
            .archive => table.typedResult(arena, payload, try archive_codec.errorType(table, arena)),
            .codec => table.typedResult(arena, payload, try codec_sequence.errorType(table, arena)),
            .ssh => table.typedResult(arena, payload, try host_ssh.family(table, arena)),
            .process => table.typedResult(arena, payload, try table.processError(arena)),
        };
    }

    pub fn matches(failure: Failure, view: types.RuntimeView, ty: types.Type) bool {
        return switch (failure) {
            .untyped => false,
            .network => view.desc(ty) == .error_family and host_net.matchesFamily(view, view.desc(ty).error_family),
            .archive => archive_codec.isErrorFamily(view, ty),
            .codec => codec_sequence.isErrorFamily(view, ty),
            .ssh => isSshError(view, ty),
            .process => view.desc(ty) == .error_family and types.isProcessErrorFamily(view.desc(ty).error_family),
        };
    }
};

pub const Signature = struct {
    owner: Owner,
    module: []const u8,
    name: []const u8,
    params: []const Param,
    output: Output,
    fallible: bool = true,
    failure: Failure = .untyped,
    /// Refused in a pure function even when it names no effect.
    impure: bool = false,
    effects: []const ast.Effect,
    /// Implemented by the isolated evaluator used for multi-worker par-map.
    worker_supported: bool = false,

    pub fn forbidsPure(signature: Signature) bool {
        return signature.impure or signature.effects.len != 0;
    }

    pub fn readsCodec(signature: Signature) bool {
        if (signature.owner != .module or !std.mem.eql(u8, signature.name, "read")) return false;
        return std.mem.eql(u8, signature.module, "codec") or std.mem.eql(u8, signature.module, "toml") or
            std.mem.eql(u8, signature.module, "csv") or std.mem.eql(u8, signature.module, "json");
    }
};

/// The operand of a call that reads an archive from a path, Bytes or a stream.
pub fn archiveSource(call: Call) ?usize {
    return switch (call) {
        .archive_list, .archive_extract => 0,
        .root_extract => 1,
        else => null,
    };
}

/// Calls whose stream a pipeline reads without a `?`; a failure to open one
/// ends the program there.
pub fn streamCall(call: Call) bool {
    return switch (call) {
        .fs_files, .fs_children, .fs_walk, .fs_dirs, .linux_open_files, .process_list, .process_threads, .process_port, .process_ports, .unix_reap_child_events => true,
        else => false,
    };
}

pub fn codecSchemaCall(call: Call) bool {
    return call == .codec_decode_as or call == .codec_read_as;
}

const fs: []const ast.Effect = &.{.fs};
const process: []const ast.Effect = &.{.process};
const descriptor_io: []const ast.Effect = &.{ .process, .net };
const net: []const ast.Effect = &.{.net};
const cancellable_lookup = @import("builtin").os.tag == .linux and @import("builtin").abi.isMusl();
const ssh_io: []const ast.Effect = &.{};

const signature_values: std.enums.EnumFieldStruct(Call, Signature, null) = .{
    .fs_lock = .{ .owner = .module, .module = "fs", .name = "lock", .output = .fs_lock, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "shared", .arg = .bool, .optional = true },
        .{ .name = "nonblocking", .arg = .bool, .optional = true },
        .{ .name = "mode", .arg = .int, .optional = true },
    } },
    .fs_unlock = .{ .owner = .module, .module = "fs", .name = "unlock", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "lock", .arg = .fs_lock },
    } },
    .fs_open_file = .{ .owner = .module, .module = "fs", .name = "open_file", .output = .fs_file, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "writable", .arg = .bool, .optional = true },
        .{ .name = "create", .arg = .bool, .optional = true },
        .{ .name = "exclusive", .arg = .bool, .optional = true },
    } },
    .fs_set_range = .{ .owner = .module, .module = "fs", .name = "set_range", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "file", .arg = .fs_file },
        .{ .name = "offset", .arg = .uint },
        .{ .name = "length", .arg = .uint },
        .{ .name = "mode", .arg = .fs_range_mode },
    } },
    .fs_range_blocked = .{ .owner = .module, .module = "fs", .name = "range_blocked", .output = .bool, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "file", .arg = .fs_file },
        .{ .name = "offset", .arg = .uint },
        .{ .name = "length", .arg = .uint },
        .{ .name = "mode", .arg = .fs_range_mode },
    } },
    .file_close = .{ .owner = .file_method, .module = "FsFile", .name = "close", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{} },
    .file_read_at = .{ .owner = .file_method, .module = "FsFile", .name = "read_at", .output = .bytes, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "offset", .arg = .uint },
        .{ .name = "length", .arg = .uint },
    } },
    .file_write_at = .{ .owner = .file_method, .module = "FsFile", .name = "write_at", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "offset", .arg = .uint },
        .{ .name = "data", .arg = .text_or_bytes },
    } },
    .file_size = .{ .owner = .file_method, .module = "FsFile", .name = "size", .output = .int, .effects = fs, .worker_supported = true, .params = &.{} },
    .file_identity = .{ .owner = .file_method, .module = "FsFile", .name = "identity", .output = .file_identity, .effects = fs, .worker_supported = true, .params = &.{} },
    .file_resize = .{ .owner = .file_method, .module = "FsFile", .name = "resize", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "size", .arg = .uint },
    } },
    .file_sync = .{ .owner = .file_method, .module = "FsFile", .name = "sync", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "durability", .arg = .fs_durability, .optional = true },
    } },
    .file_sync_data = .{ .owner = .file_method, .module = "FsFile", .name = "sync_data", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{} },
    .fs_lock_identity = .{ .owner = .module, .module = "fs", .name = "lock_identity", .output = .file_identity, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "lock", .arg = .fs_lock }} },
    .fs_rewrite_locked = .{ .owner = .module, .module = "fs", .name = "rewrite_locked", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "lock", .arg = .fs_lock },
        .{ .name = "data", .arg = .bytes },
    } },
    .fs_tempdir = .{ .owner = .module, .module = "fs", .name = "tempdir", .output = .fs_root, .effects = fs, .worker_supported = true, .params = &.{} },
    .root_close = .{ .owner = .root_method, .module = "FsRoot", .name = "close", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{} },
    .root_path = .{ .owner = .root_method, .module = "FsRoot", .name = "host_path", .output = .path, .effects = fs, .worker_supported = true, .params = &.{} },
    .root_exists = .{ .owner = .root_method, .module = "FsRoot", .name = "exists", .output = .bool, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .root_open_root = .{ .owner = .root_method, .module = "FsRoot", .name = "open_root", .output = .fs_root, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
    } },
    .root_read_text = .{ .owner = .root_method, .module = "FsRoot", .name = "read_text", .output = .str, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
    } },
    .root_write = .{ .owner = .root_method, .module = "FsRoot", .name = "write", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "data", .arg = .text_or_bytes },
    } },
    .root_read_bytes = .{ .owner = .root_method, .module = "FsRoot", .name = "read_bytes", .output = .bytes, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
    } },
    .root_read_chunks = .{ .owner = .root_method, .module = "FsRoot", .name = "read_chunks", .output = .byte_stream, .effects = fs, .params = &.{
        .{ .name = "path", .arg = .rel_path },
    } },
    .root_mkdir = .{ .owner = .root_method, .module = "FsRoot", .name = "mkdir", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "mode", .arg = .int, .optional = true },
        .{ .name = "parents", .arg = .bool, .optional = true },
    } },
    .root_symlink = .{ .owner = .root_method, .module = "FsRoot", .name = "symlink", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "target", .arg = .path, .labeled = true },
        .{ .name = "path", .arg = .rel_path, .labeled = true },
        .{ .name = "parents", .arg = .bool, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .root_children = .{ .owner = .root_method, .module = "FsRoot", .name = "children", .output = .root_children, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "max_entries", .arg = .int, .optional = true },
        .{ .name = "ordered", .arg = .bool, .optional = true },
    } },
    .root_filesystem_stats = .{ .owner = .root_method, .module = "FsRoot", .name = "filesystem_stats", .output = .root_filesystem_stats, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
    } },
    .root_fsync = .{ .owner = .root_method, .module = "FsRoot", .name = "fsync", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "durability", .arg = .fs_durability, .optional = true },
    } },
    .root_syncfs = .{ .owner = .root_method, .module = "FsRoot", .name = "syncfs", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{} },
    .root_tempdir = .{ .owner = .root_method, .module = "FsRoot", .name = "tempdir", .output = .fs_root, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "prefix", .arg = .str, .optional = true },
    } },
    .root_stat = .{ .owner = .root_method, .module = "FsRoot", .name = "stat", .output = .stat, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .root_read_regular = .{ .owner = .root_method, .module = "FsRoot", .name = "read_regular", .output = .regular_file, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "max_bytes", .arg = .int, .optional = true },
    } },
    .root_write_atomic = .{ .owner = .root_method, .module = "FsRoot", .name = "write_atomic", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "data", .arg = .text_or_bytes },
        .{ .name = "mode", .arg = .int, .optional = true },
        .{ .name = "replace", .arg = .str, .optional = true },
        .{ .name = "durability", .arg = .fs_durability, .optional = true },
    } },
    .root_chmod = .{ .owner = .root_method, .module = "FsRoot", .name = "chmod", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "mode", .arg = .int },
    } },
    .root_remove = .{ .owner = .root_method, .module = "FsRoot", .name = "remove", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
        .{ .name = "dir", .arg = .bool, .optional = true },
    } },
    .root_rename = .{ .owner = .root_method, .module = "FsRoot", .name = "rename", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "from", .arg = .rel_path, .labeled = true },
        .{ .name = "to", .arg = .rel_path, .labeled = true },
        .{ .name = "replace", .arg = .bool, .optional = true },
    } },
    .root_readlink = .{ .owner = .root_method, .module = "FsRoot", .name = "readlink", .output = .path, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .rel_path },
    } },
    .fs_stat = .{ .owner = .module, .module = "fs", .name = "stat", .output = .stat, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_link = .{ .owner = .module, .module = "fs", .name = "link", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_mkfifo = .{ .owner = .module, .module = "fs", .name = "mkfifo", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "mode", .arg = .int },
    } },
    .fs_install = .{ .owner = .module, .module = "fs", .name = "install", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "mode", .arg = .int },
        .{ .name = "parents", .arg = .bool, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .fs_xattr_list = .{ .owner = .module, .module = "fs", .name = "xattr_list", .output = .str_list, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_xattr_get = .{ .owner = .module, .module = "fs", .name = "xattr_get", .output = .bytes, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "name", .arg = .str },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_xattr_set = .{ .owner = .module, .module = "fs", .name = "xattr_set", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "name", .arg = .str },
        .{ .name = "value", .arg = .bytes },
        .{ .name = "mode", .arg = .str, .optional = true },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_xattr_remove = .{ .owner = .module, .module = "fs", .name = "xattr_remove", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "name", .arg = .str },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_access = .{ .owner = .module, .module = "fs", .name = "access", .output = .bool, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "read", .arg = .bool, .optional = true },
        .{ .name = "write", .arg = .bool, .optional = true },
        .{ .name = "execute", .arg = .bool, .optional = true },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_sync_path = .{ .owner = .module, .module = "fs", .name = "sync_path", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "mode", .arg = .str, .optional = true },
    } },
    .fs_rename_exchange = .{ .owner = .module, .module = "fs", .name = "rename_exchange", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
    } },
    .fs_rename_noreplace = .{ .owner = .module, .module = "fs", .name = "rename_noreplace", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
    } },
    .fs_path_limits = .{ .owner = .module, .module = "fs", .name = "path_limits", .output = .path_limits, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .fs_tempdir_in = .{ .owner = .module, .module = "fs", .name = "tempdir_in", .output = .fs_root, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "directory", .arg = .path },
    } },
    .fs_mknod = .{ .owner = .module, .module = "fs", .name = "mknod", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "kind", .arg = .str },
        .{ .name = "mode", .arg = .int },
        .{ .name = "major", .arg = .int, .optional = true },
        .{ .name = "minor", .arg = .int, .optional = true },
    } },
    .fs_makedev = .{ .owner = .module, .module = "fs", .name = "makedev", .output = .int, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "major", .arg = .int },
        .{ .name = "minor", .arg = .int },
    } },
    .fs_dev_major = .{ .owner = .module, .module = "fs", .name = "dev_major", .output = .int, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "dev", .arg = .int },
    } },
    .fs_dev_minor = .{ .owner = .module, .module = "fs", .name = "dev_minor", .output = .int, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "dev", .arg = .int },
    } },
    .fs_data_ranges = .{ .owner = .module, .module = "fs", .name = "data_ranges", .output = .data_ranges, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .fs_gitroot = .{ .owner = .module, .module = "fs", .name = "gitroot", .output = .path, .effects = fs, .worker_supported = true, .params = &.{} },
    .fs_copy_tree = .{ .owner = .module, .module = "fs", .name = "copy_tree", .output = .copy_tree, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "parents", .arg = .bool, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_statvfs = .{ .owner = .module, .module = "fs", .name = "statvfs", .output = .statvfs, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .fs_filesystem_stats = .{ .owner = .module, .module = "fs", .name = "filesystem_stats", .output = .filesystem_stats, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .fs_executable = .{ .owner = .module, .module = "fs", .name = "executable", .output = .bool, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "mode", .arg = .int },
    } },
    .fs_group_executable = .{ .owner = .module, .module = "fs", .name = "group_executable", .output = .bool, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "mode", .arg = .int },
    } },
    .fs_other_executable = .{ .owner = .module, .module = "fs", .name = "other_executable", .output = .bool, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "mode", .arg = .int },
    } },
    .fs_owner_executable = .{ .owner = .module, .module = "fs", .name = "owner_executable", .output = .bool, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "mode", .arg = .int },
    } },
    .fs_setgid = .{ .owner = .module, .module = "fs", .name = "setgid", .output = .bool, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "mode", .arg = .int },
    } },
    .fs_setuid = .{ .owner = .module, .module = "fs", .name = "setuid", .output = .bool, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "mode", .arg = .int },
    } },
    .fs_sticky = .{ .owner = .module, .module = "fs", .name = "sticky", .output = .bool, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "mode", .arg = .int },
    } },
    .fs_world_writable = .{ .owner = .module, .module = "fs", .name = "world_writable", .output = .bool, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "mode", .arg = .int },
    } },
    .fs_fsync = .{ .owner = .module, .module = "fs", .name = "fsync", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "durability", .arg = .fs_durability, .optional = true },
    } },
    .fs_root_install_file = .{ .owner = .module, .module = "fs", .name = "root_install_file", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source_root", .arg = .fs_root },
        .{ .name = "source", .arg = .rel_path },
        .{ .name = "dest_root", .arg = .fs_root },
        .{ .name = "dest", .arg = .rel_path },
        .{ .name = "mode", .arg = .int },
        .{ .name = "parents", .arg = .bool, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .fs_root_install_file_sha256 = .{ .owner = .module, .module = "fs", .name = "root_install_file_sha256", .output = .digest, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source_root", .arg = .fs_root },
        .{ .name = "source", .arg = .rel_path },
        .{ .name = "dest_root", .arg = .fs_root },
        .{ .name = "dest", .arg = .rel_path },
        .{ .name = "mode", .arg = .int },
        .{ .name = "parents", .arg = .bool, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .fs_sync = .{ .owner = .module, .module = "fs", .name = "sync", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{} },
    .fs_mounts = .{ .owner = .module, .module = "fs", .name = "mounts", .output = .mounts, .effects = fs, .worker_supported = true, .params = &.{} },
    .fs_mount_for = .{ .owner = .module, .module = "fs", .name = "mount_for", .output = .mount, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .fs_temp_sibling = .{ .owner = .module, .module = "fs", .name = "temp_sibling", .output = .path, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .fs_tempfile = .{ .owner = .module, .module = "fs", .name = "tempfile", .output = .temp_file, .effects = fs, .worker_supported = true, .params = &.{} },
    .fs_copy_file = .{ .owner = .module, .module = "fs", .name = "copy_file", .output = .copy_file, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "sparse", .arg = .str, .optional = true },
        .{ .name = "reflink", .arg = .str, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
        .{ .name = "mode", .arg = .optional_int, .optional = true },
        .{ .name = "force", .arg = .bool, .optional = true },
    } },
    .fs_chown = .{ .owner = .module, .module = "fs", .name = "chown", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "owner", .arg = .user_record },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_chgrp = .{ .owner = .module, .module = "fs", .name = "chgrp", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "group", .arg = .group_record },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .fs_set_owner = .{ .owner = .module, .module = "fs", .name = "set_owner", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "uid", .arg = .optional_int, .optional = true },
        .{ .name = "gid", .arg = .optional_int, .optional = true },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .path_parse_bytes = .{ .owner = .path_type, .module = "Path", .name = "parse_bytes", .output = .path, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "bytes", .arg = .bytes },
    } },
    .path_absolute = .{ .owner = .module, .module = "path", .name = "absolute", .output = .path, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .path_kind = .{ .owner = .path_method, .module = "Path", .name = "kind", .output = .optional_str, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .path_write_new = .{ .owner = .path_method, .module = "Path", .name = "write_new", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .text_or_bytes },
    } },
    .path_write_atomic = .{ .owner = .path_method, .module = "Path", .name = "write_atomic", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .text_or_bytes },
        .{ .name = "durability", .arg = .fs_durability },
    } },
    .path_resolve_lenient = .{ .owner = .path_method, .module = "Path", .name = "resolve_lenient", .output = .path, .effects = fs, .worker_supported = true, .params = &.{} },
    .path_metadata = .{ .owner = .path_method, .module = "Path", .name = "metadata", .output = .metadata, .effects = fs, .worker_supported = true, .params = &.{} },
    .path_du = .{ .owner = .path_method, .module = "Path", .name = "du", .output = .int, .effects = fs, .worker_supported = true, .params = &.{} },
    .path_is_file = .{ .owner = .path_method, .module = "Path", .name = "is_file", .output = .bool, .effects = fs, .worker_supported = true, .params = &.{} },
    .path_executable = .{ .owner = .path_method, .module = "Path", .name = "executable", .output = .bool, .effects = fs, .worker_supported = true, .params = &.{} },
    .path_is_symlink = .{ .owner = .path_method, .module = "Path", .name = "is_symlink", .output = .bool, .effects = fs, .worker_supported = true, .params = &.{} },
    .path_readlink = .{ .owner = .path_method, .module = "Path", .name = "readlink", .output = .path, .effects = fs, .worker_supported = true, .params = &.{} },
    .path_symlink = .{ .owner = .path_method, .module = "Path", .name = "symlink", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "to", .arg = .path, .labeled = true },
    } },
    .path_chmod = .{ .owner = .path_method, .module = "Path", .name = "chmod", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "mode", .arg = .int },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
    } },
    .path_remove = .{ .owner = .path_method, .module = "Path", .name = "remove", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "missing_ok", .arg = .bool, .optional = true },
    } },
    .path_rename = .{ .owner = .path_method, .module = "Path", .name = "rename", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "to", .arg = .path, .labeled = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .path_truncate = .{ .owner = .path_method, .module = "Path", .name = "truncate", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "size", .arg = .int },
    } },
    .path_copy = .{ .owner = .path_method, .module = "Path", .name = "copy", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "to", .arg = .path, .labeled = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .path_hardlink = .{ .owner = .path_method, .module = "Path", .name = "hardlink", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "at", .arg = .path, .labeled = true },
    } },
    .path_glob = .{ .owner = .path_method, .module = "Path", .name = "glob", .output = .path_list, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "pattern", .arg = .str },
    } },
    .path_rglob = .{ .owner = .path_method, .module = "Path", .name = "rglob", .output = .path_list, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "pattern", .arg = .str },
    } },
    .path_remove_dir = .{ .owner = .path_method, .module = "Path", .name = "remove_dir", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{} },
    .path_write_lines = .{ .owner = .path_method, .module = "Path", .name = "write_lines", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "lines", .arg = .str_list },
    } },
    .path_unlink = .{ .owner = .path_method, .module = "Path", .name = "unlink", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{} },
    .path_touch = .{ .owner = .path_method, .module = "Path", .name = "touch", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "create", .arg = .bool, .optional = true },
    } },
    .path_relative_to = .{ .owner = .path_method, .module = "Path", .name = "relative_to", .output = .path, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "base", .arg = .path },
    } },
    .path_components = .{ .owner = .path_method, .module = "Path", .name = "components", .output = .path_list, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .bytes_compare = .{ .owner = .bytes_method, .module = "Bytes", .name = "compare", .output = .bytes_comparison, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "other", .arg = .bytes },
    } },
    .bytes_strings = .{ .owner = .bytes_method, .module = "Bytes", .name = "strings", .output = .str_list, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "min_len", .arg = .int, .optional = true },
    } },
    .float_sqrt = .{ .owner = .float_method, .module = "Float", .name = "sqrt", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_asin = .{ .owner = .float_method, .module = "Float", .name = "asin", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_acos = .{ .owner = .float_method, .module = "Float", .name = "acos", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_atan = .{ .owner = .float_method, .module = "Float", .name = "atan", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_ln = .{ .owner = .float_method, .module = "Float", .name = "ln", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_exp = .{ .owner = .float_method, .module = "Float", .name = "exp", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_sin = .{ .owner = .float_method, .module = "Float", .name = "sin", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_cos = .{ .owner = .float_method, .module = "Float", .name = "cos", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_tan = .{ .owner = .float_method, .module = "Float", .name = "tan", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .unix_open_fd = .{ .owner = .module, .module = "unix", .name = "open_fd", .output = .int, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "write", .arg = .bool, .optional = true },
        .{ .name = "nonblock", .arg = .bool, .optional = true },
        .{ .name = "flags", .arg = .str_list, .optional = true },
    } },
    .unix_close_fd = .{ .owner = .module, .module = "unix", .name = "close_fd", .output = .unit, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "fd", .arg = .int },
    } },
    .unix_read_fd = .{ .owner = .module, .module = "unix", .name = "read_fd", .output = .bytes, .effects = descriptor_io, .worker_supported = true, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "max_bytes", .arg = .int },
    } },
    .unix_write_fd = .{ .owner = .module, .module = "unix", .name = "write_fd", .output = .int, .effects = descriptor_io, .worker_supported = true, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "data", .arg = .bytes },
    } },
    .unix_write_all_fd = .{ .owner = .module, .module = "unix", .name = "write_all_fd", .output = .unit, .effects = descriptor_io, .worker_supported = true, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "data", .arg = .bytes },
    } },
    .unix_seek_fd = .{ .owner = .module, .module = "unix", .name = "seek_fd", .output = .int, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "offset", .arg = .int },
        .{ .name = "whence", .arg = .str, .optional = true },
    } },
    .unix_fd_info = .{ .owner = .module, .module = "unix", .name = "fd_info", .output = .fd_status, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
    } },
    .unix_fd_stat = .{ .owner = .module, .module = "unix", .name = "fd_stat", .output = .stat, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
    } },
    .unix_redirect_fd = .{ .owner = .module, .module = "unix", .name = "redirect_fd", .output = .unit, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "path", .arg = .path },
        .{ .name = "write", .arg = .bool, .optional = true },
        .{ .name = "append", .arg = .bool, .optional = true },
        .{ .name = "mode", .arg = .int, .optional = true },
        .{ .name = "exact_create_mode", .arg = .bool, .optional = true },
    } },
    .bytes_read_at = .{ .owner = .module, .module = "bytes", .name = "read_at", .output = .bytes, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "offset", .arg = .int },
        .{ .name = "length", .arg = .int },
        .{ .name = "regular", .arg = .bool, .optional = true },
    } },
    .bytes_squeeze = .{ .owner = .module, .module = "bytes", .name = "squeeze", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
        .{ .name = "byte", .arg = .int },
    } },
    .io_stdin_read = .{ .owner = .module, .module = "io", .name = "stdin_read", .output = .bytes, .effects = &.{.io}, .params = &.{
        .{ .name = "max_bytes", .arg = .int },
    } },
    .env_entries = .{ .owner = .module, .module = "env", .name = "entries", .output = .env_entries, .effects = &.{.env}, .worker_supported = true, .params = &.{} },
    .process_which = .{ .owner = .module, .module = "process", .name = "which", .output = .path, .effects = process, .worker_supported = true, .params = &.{.{ .name = "name", .arg = .process_word }} },
    .system_uname = .{ .owner = .module, .module = "system", .name = "uname", .output = .uname, .effects = &.{.env}, .worker_supported = true, .params = &.{} },
    .system_hostname = .{ .owner = .module, .module = "system", .name = "hostname", .output = .str, .effects = &.{.env}, .worker_supported = true, .params = &.{} },
    .system_memory = .{ .owner = .module, .module = "system", .name = "memory", .output = .system_memory, .effects = &.{.env}, .worker_supported = true, .params = &.{} },
    .system_os_release = .{ .owner = .module, .module = "system", .name = "os_release", .output = .system_os_release, .effects = &.{.env}, .worker_supported = true, .params = &.{} },
    .system_execution_units = .{ .owner = .module, .module = "system", .name = "execution_units", .output = .system_execution_units, .effects = &.{.env}, .worker_supported = true, .params = &.{} },
    .cpu_count = .{ .owner = .module, .module = "cpu", .name = "count", .output = .int, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .applet_current_exe = .{ .owner = .module, .module = "applet", .name = "current_exe", .output = .path, .effects = process, .params = &.{} },
    .applet_current_euid = .{ .owner = .module, .module = "applet", .name = "current_euid", .output = .int, .fallible = false, .effects = process, .params = &.{} },
    .applet_test_host = .{ .owner = .module, .module = "applet", .name = "test_host", .output = .bool, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .applet_hash_password = .{ .owner = .module, .module = "applet", .name = "hash_password", .output = .str, .effects = process, .params = &.{ .{ .name = "password", .arg = .str }, .{ .name = "algorithm", .arg = .str } } },
    .applet_verify_password = .{ .owner = .module, .module = "applet", .name = "verify_password", .output = .bool, .fallible = false, .effects = process, .params = &.{ .{ .name = "password", .arg = .str }, .{ .name = "hash", .arg = .str } } },
    .applet_login_session = .{ .owner = .module, .module = "applet", .name = "login_session", .output = .int, .effects = process, .params = &.{
        .{ .name = "user", .arg = .user_record },
        .{ .name = "preserve_env", .arg = .bool },
        .{ .name = "host", .arg = .str },
    } },
    .applet_su_session = .{ .owner = .module, .module = "applet", .name = "su_session", .output = .int, .effects = process, .params = &.{
        .{ .name = "user", .arg = .user_record },
        .{ .name = "login", .arg = .bool },
        .{ .name = "preserve_env", .arg = .bool },
        .{ .name = "shell", .arg = .optional_path },
        .{ .name = "command", .arg = .str },
        .{ .name = "extra_args", .arg = .str_list },
    } },
    .applet_sulogin_session = .{ .owner = .module, .module = "applet", .name = "sulogin_session", .output = .int, .effects = process, .params = &.{.{ .name = "user", .arg = .user_record }} },
    .user_current = .{ .owner = .module, .module = "user", .name = "current", .output = .user_record, .effects = fs, .worker_supported = true, .params = &.{} },
    .user_add = .{ .owner = .module, .module = "user", .name = "add", .output = .user_record, .effects = fs, .params = &.{
        .{ .name = "name", .arg = .str },
        .{ .name = "uid", .arg = .int, .optional = true },
        .{ .name = "gid", .arg = .int, .optional = true },
        .{ .name = "home", .arg = .path, .optional = true },
        .{ .name = "shell", .arg = .path, .optional = true },
        .{ .name = "gecos", .arg = .str, .optional = true },
    } },
    .user_lookup = .{ .owner = .module, .module = "user", .name = "lookup", .output = .user_record, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "name", .arg = .str }} },
    .user_by_uid = .{ .owner = .module, .module = "user", .name = "by_uid", .output = .user_record, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "uid", .arg = .int }} },
    .user_groups = .{ .owner = .module, .module = "user", .name = "groups", .output = .int_list, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "name", .arg = .str },
        .{ .name = "primary_gid", .arg = .optional_int, .optional = true },
    } },
    .group_current = .{ .owner = .module, .module = "group", .name = "current", .output = .group_record, .effects = fs, .worker_supported = true, .params = &.{} },
    .group_add = .{ .owner = .module, .module = "group", .name = "add", .output = .group_record, .effects = fs, .params = &.{
        .{ .name = "name", .arg = .str },
        .{ .name = "gid", .arg = .int, .optional = true },
    } },
    .group_lookup = .{ .owner = .module, .module = "group", .name = "lookup", .output = .group_record, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "name", .arg = .str }} },
    .group_by_gid = .{ .owner = .module, .module = "group", .name = "by_gid", .output = .group_record, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "gid", .arg = .int }} },
    .unix_id = .{ .owner = .module, .module = "unix", .name = "id", .output = .unix_id, .effects = process, .worker_supported = true, .params = &.{} },
    .fs_umask = .{ .owner = .module, .module = "fs", .name = "umask", .output = .int, .effects = fs, .worker_supported = @import("builtin").os.tag == .linux, .params = &.{} },
    .linux_file_attrs = .{ .owner = .module, .module = "linux", .name = "file_attrs", .output = .linux_file_attrs, .effects = process, .params = &.{.{ .name = "path", .arg = .path }} },
    .linux_set_file_attrs = .{ .owner = .module, .module = "linux", .name = "set_file_attrs", .output = .unit, .effects = process, .params = &.{ .{ .name = "path", .arg = .path }, .{ .name = "flags", .arg = .int } } },
    .linux_file_version = .{ .owner = .module, .module = "linux", .name = "file_version", .output = .int, .effects = process, .params = &.{.{ .name = "path", .arg = .path }} },
    .linux_set_file_version = .{ .owner = .module, .module = "linux", .name = "set_file_version", .output = .unit, .effects = process, .params = &.{ .{ .name = "path", .arg = .path }, .{ .name = "version", .arg = .int } } },
    .linux_file_project = .{ .owner = .module, .module = "linux", .name = "file_project", .output = .int, .effects = process, .params = &.{.{ .name = "path", .arg = .path }} },
    .linux_set_file_project = .{ .owner = .module, .module = "linux", .name = "set_file_project", .output = .unit, .effects = process, .params = &.{ .{ .name = "path", .arg = .path }, .{ .name = "project", .arg = .int } } },
    .linux_partition_table = .{ .owner = .module, .module = "linux", .name = "partition_table", .output = .linux_partition_table, .effects = process, .params = &.{.{ .name = "device", .arg = .path }} },
    .linux_write_partition_table = .{ .owner = .module, .module = "linux", .name = "write_partition_table", .output = .unit, .effects = process, .params = &.{ .{ .name = "device", .arg = .path }, .{ .name = "table", .arg = .record } } },
    .linux_posix_semaphore_value = .{ .owner = .module, .module = "linux", .name = "posix_semaphore_value", .output = .int, .effects = process, .params = &.{.{ .name = "name", .arg = .bytes }} },
    .linux_posix_message_queue_messages = .{ .owner = .module, .module = "linux", .name = "posix_message_queue_messages", .output = .int, .effects = process, .params = &.{.{ .name = "name", .arg = .bytes }} },
    .linux_system_v_semaphore_element = .{ .owner = .module, .module = "linux", .name = "system_v_semaphore_element", .output = .linux_semaphore_element, .effects = process, .params = &.{ .{ .name = "id", .arg = .int }, .{ .name = "index", .arg = .int } } },
    .linux_sample = .{ .owner = .module, .module = "linux", .name = "sample", .output = .linux_sample, .effects = fs, .params = &.{.{ .name = "proc_root", .arg = .optional_path, .optional = true }} },
    .linux_open_files = .{ .owner = .module, .module = "linux", .name = "open_files", .output = .linux_open_files, .effects = process, .params = &.{.{ .name = "pid", .arg = .int, .optional = true }} },
    .linux_namespaces = .{ .owner = .module, .module = "linux", .name = "namespaces", .output = .linux_namespaces, .effects = process, .params = &.{.{ .name = "pid", .arg = .optional_int, .optional = true }} },
    .linux_privileges = .{ .owner = .module, .module = "linux", .name = "privileges", .output = .linux_privileges, .effects = process, .worker_supported = true, .params = &.{} },
    .linux_recvfrom = .{ .owner = .module, .module = "linux", .name = "recvfrom", .output = .linux_received_message, .effects = descriptor_io, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "max_bytes", .arg = .int }, .{ .name = "flags", .arg = .int, .optional = true }, .{ .name = "rights", .arg = .str, .optional = true } } },
    .linux_getpeername = .{ .owner = .module, .module = "linux", .name = "getpeername", .output = .linux_socket_address, .effects = process, .params = &.{ .{ .name = "fd", .arg = .int } } },
    .linux_setsockopt_int = .{ .owner = .module, .module = "linux", .name = "setsockopt_int", .output = .unit, .effects = process, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "level", .arg = .int }, .{ .name = "option", .arg = .int }, .{ .name = "value", .arg = .int } } },
    .linux_getsockopt_int = .{ .owner = .module, .module = "linux", .name = "getsockopt_int", .output = .int, .effects = process, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "level", .arg = .int }, .{ .name = "option", .arg = .int } } },
    .linux_setsockopt_bytes = .{ .owner = .module, .module = "linux", .name = "setsockopt_bytes", .output = .unit, .effects = process, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "level", .arg = .int }, .{ .name = "option", .arg = .int }, .{ .name = "value", .arg = .bytes } } },
    .linux_getsockopt_bytes = .{ .owner = .module, .module = "linux", .name = "getsockopt_bytes", .output = .bytes, .effects = process, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "level", .arg = .int }, .{ .name = "option", .arg = .int }, .{ .name = "length", .arg = .int } } },
    .linux_set_socket_timeout = .{ .owner = .module, .module = "linux", .name = "set_socket_timeout", .output = .unit, .effects = process, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "option", .arg = .int }, .{ .name = "timeout_ms", .arg = .int } } },
    .linux_netlink_open = .{ .owner = .module, .module = "linux", .name = "netlink_open", .output = .int, .effects = process, .params = &.{ .{ .name = "protocol", .arg = .int }, .{ .name = "groups", .arg = .int, .optional = true } } },
    .linux_netlink_request = .{ .owner = .module, .module = "linux", .name = "netlink_request", .output = .linux_netlink_messages, .effects = process, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "message_type", .arg = .int }, .{ .name = "flags", .arg = .int }, .{ .name = "payload", .arg = .bytes }, .{ .name = "seq", .arg = .int, .optional = true }, .{ .name = "timeout_ms", .arg = .int, .optional = true } } },
    .linux_netlink_route_request = .{ .owner = .module, .module = "linux", .name = "netlink_route_request", .output = .linux_netlink_ack, .effects = process, .params = &.{ .{ .name = "message_type", .arg = .int }, .{ .name = "flags", .arg = .int }, .{ .name = "payload", .arg = .bytes }, .{ .name = "timeout_ms", .arg = .int } } },
    .linux_genl_family_id = .{ .owner = .module, .module = "linux", .name = "genl_family_id", .output = .int, .effects = process, .params = &.{ .{ .name = "name", .arg = .str } } },
    .linux_ioctl = .{ .owner = .module, .module = "linux", .name = "ioctl", .output = .bytes, .effects = process, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "request", .arg = .int }, .{ .name = "input", .arg = .bytes }, .{ .name = "out_len", .arg = .int } } },
    .linux_link_up = .{ .owner = .module, .module = "linux", .name = "link_up", .output = .unit, .effects = descriptor_io, .params = &.{ .{ .name = "interface", .arg = .str } } },
    .linux_link_down = .{ .owner = .module, .module = "linux", .name = "link_down", .output = .unit, .effects = descriptor_io, .params = &.{ .{ .name = "interface", .arg = .str } } },
    .linux_set_ipv4_address = .{ .owner = .module, .module = "linux", .name = "set_ipv4_address", .output = .unit, .effects = descriptor_io, .params = &.{ .{ .name = "interface", .arg = .str }, .{ .name = "address", .arg = .str }, .{ .name = "netmask", .arg = .str } } },
    .linux_flush_ipv4_addresses = .{ .owner = .module, .module = "linux", .name = "flush_ipv4_addresses", .output = .unit, .effects = descriptor_io, .params = &.{ .{ .name = "interface", .arg = .str } } },
    .linux_add_default_ipv4_route = .{ .owner = .module, .module = "linux", .name = "add_default_ipv4_route", .output = .unit, .effects = descriptor_io, .params = &.{ .{ .name = "gateway", .arg = .str }, .{ .name = "interface", .arg = .str, .optional = true } } },
    .linux_del_default_ipv4_route = .{ .owner = .module, .module = "linux", .name = "del_default_ipv4_route", .output = .unit, .effects = descriptor_io, .params = &.{ .{ .name = "gateway", .arg = .str }, .{ .name = "interface", .arg = .str } } },
    .linux_network_dump = .{ .owner = .module, .module = "linux", .name = "network_dump", .output = .linux_network_dump, .effects = process, .params = &.{} },
    .linux_sg_io = .{ .owner = .module, .module = "linux", .name = "sg_io", .output = .linux_sg_io, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "cdb", .arg = .bytes },
        .{ .name = "data_len", .arg = .uint, .optional = true },
        .{ .name = "timeout_ms", .arg = .uint, .optional = true },
    } },
    .linux_sg_io_command = .{ .owner = .module, .module = "linux", .name = "sg_io_command", .output = .linux_sg_io, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "cdb", .arg = .bytes },
        .{ .name = "data_len", .arg = .storage_data },
        .{ .name = "timeout_ms", .arg = .uint, .optional = true },
    } },
    .linux_ata_identify = .{ .owner = .module, .module = "linux", .name = "ata_identify", .output = .linux_ata_result, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "cdb_size", .arg = .uint, .optional = true },
    } },
    .linux_ata_smart_read_data = .{ .owner = .module, .module = "linux", .name = "ata_smart_read_data", .output = .linux_ata_result, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "cdb_size", .arg = .uint, .optional = true },
    } },
    .linux_ata_smart_read_thresholds = .{ .owner = .module, .module = "linux", .name = "ata_smart_read_thresholds", .output = .linux_ata_result, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "cdb_size", .arg = .uint, .optional = true },
    } },
    .linux_ata_smart_read_log = .{ .owner = .module, .module = "linux", .name = "ata_smart_read_log", .output = .linux_ata_result, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "log_address", .arg = .uint },
        .{ .name = "sectors", .arg = .uint, .optional = true },
        .{ .name = "cdb_size", .arg = .uint, .optional = true },
    } },
    .linux_ata_smart_status = .{ .owner = .module, .module = "linux", .name = "ata_smart_status", .output = .linux_ata_smart_status, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "cdb_size", .arg = .uint, .optional = true },
    } },
    .linux_ata_smart_enable = .{ .owner = .module, .module = "linux", .name = "ata_smart_enable", .output = .linux_ata_result, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "cdb_size", .arg = .uint, .optional = true },
    } },
    .linux_ata_smart_disable = .{ .owner = .module, .module = "linux", .name = "ata_smart_disable", .output = .linux_ata_result, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "cdb_size", .arg = .uint, .optional = true },
    } },
    .linux_ata_smart_start_self_test = .{ .owner = .module, .module = "linux", .name = "ata_smart_start_self_test", .output = .linux_ata_result, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "kind", .arg = .str },
        .{ .name = "cdb_size", .arg = .uint, .optional = true },
    } },
    .linux_nvme_namespace_id = .{ .owner = .module, .module = "linux", .name = "nvme_namespace_id", .output = .uint, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
    } },
    .linux_nvme_admin = .{ .owner = .module, .module = "linux", .name = "nvme_admin", .output = .linux_nvme_command, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "opcode", .arg = .uint },
        .{ .name = "data_len", .arg = .uint, .optional = true },
        .{ .name = "nsid", .arg = .uint, .optional = true },
        .{ .name = "cdw10", .arg = .uint, .optional = true },
        .{ .name = "cdw11", .arg = .uint, .optional = true },
        .{ .name = "cdw12", .arg = .uint, .optional = true },
        .{ .name = "cdw13", .arg = .uint, .optional = true },
        .{ .name = "cdw14", .arg = .uint, .optional = true },
        .{ .name = "cdw15", .arg = .uint, .optional = true },
        .{ .name = "timeout_ms", .arg = .uint, .optional = true },
    } },
    .linux_nvme_admin_command = .{ .owner = .module, .module = "linux", .name = "nvme_admin_command", .output = .linux_nvme_command, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "opcode", .arg = .uint },
        .{ .name = "data_len", .arg = .storage_data },
        .{ .name = "nsid", .arg = .uint, .optional = true },
        .{ .name = "cdw10", .arg = .uint, .optional = true },
        .{ .name = "cdw11", .arg = .uint, .optional = true },
        .{ .name = "cdw12", .arg = .uint, .optional = true },
        .{ .name = "cdw13", .arg = .uint, .optional = true },
        .{ .name = "cdw14", .arg = .uint, .optional = true },
        .{ .name = "cdw15", .arg = .uint, .optional = true },
        .{ .name = "timeout_ms", .arg = .uint, .optional = true },
    } },
    .linux_nvme_identify_controller = .{ .owner = .module, .module = "linux", .name = "nvme_identify_controller", .output = .linux_nvme_command, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
    } },
    .linux_nvme_identify_namespace = .{ .owner = .module, .module = "linux", .name = "nvme_identify_namespace", .output = .linux_nvme_command, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "nsid", .arg = .uint },
    } },
    .linux_nvme_log_page = .{ .owner = .module, .module = "linux", .name = "nvme_log_page", .output = .linux_nvme_command, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "log_id", .arg = .uint },
        .{ .name = "data_len", .arg = .uint, .optional = true },
        .{ .name = "nsid", .arg = .uint, .optional = true },
    } },
    .linux_nvme_get_feature = .{ .owner = .module, .module = "linux", .name = "nvme_get_feature", .output = .linux_nvme_command, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "feature_id", .arg = .uint },
        .{ .name = "nsid", .arg = .uint, .optional = true },
        .{ .name = "select", .arg = .uint, .optional = true },
        .{ .name = "cdw11", .arg = .uint, .optional = true },
        .{ .name = "data_len", .arg = .uint, .optional = true },
    } },
    .linux_nvme_set_feature = .{ .owner = .module, .module = "linux", .name = "nvme_set_feature", .output = .linux_nvme_command, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "feature_id", .arg = .uint },
        .{ .name = "value", .arg = .uint },
        .{ .name = "nsid", .arg = .uint, .optional = true },
        .{ .name = "save", .arg = .bool, .optional = true },
    } },
    .linux_block_signatures = .{ .owner = .module, .module = "linux", .name = "block_signatures", .output = .linux_block_signatures, .effects = process, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .linux_wipe_block_signatures = .{ .owner = .module, .module = "linux", .name = "wipe_block_signatures", .output = .unit, .effects = process, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "offsets", .arg = .uint_list },
    } },
    .linux_umount = .{ .owner = .module, .module = "linux", .name = "umount", .output = .unit, .effects = process, .params = &.{
        .{ .name = "target", .arg = .path },
        .{ .name = "lazy", .arg = .bool, .optional = true },
        .{ .name = "force", .arg = .bool, .optional = true },
    } },
    .linux_blockdev_info = .{ .owner = .module, .module = "linux", .name = "blockdev_info", .output = .linux_blockdev_info, .effects = process, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .linux_blockdev_set_read_only = .{ .owner = .module, .module = "linux", .name = "blockdev_set_read_only", .output = .unit, .effects = process, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "read_only", .arg = .bool },
    } },
    .linux_blockdev_flush = .{ .owner = .module, .module = "linux", .name = "blockdev_flush", .output = .unit, .effects = process, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .linux_blockdev_reread_partition_table = .{ .owner = .module, .module = "linux", .name = "blockdev_reread_partition_table", .output = .unit, .effects = process, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .linux_fstrim = .{ .owner = .module, .module = "linux", .name = "fstrim", .output = .uint, .effects = process, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "offset", .arg = .uint, .optional = true },
        .{ .name = "length", .arg = .optional_uint, .optional = true },
        .{ .name = "minlen", .arg = .uint, .optional = true },
    } },
    .linux_fsfreeze = .{ .owner = .module, .module = "linux", .name = "fsfreeze", .output = .unit, .effects = process, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "freeze", .arg = .bool },
    } },
    .linux_set_capabilities = .{ .owner = .module, .module = "linux", .name = "set_capabilities", .output = .unit, .effects = process, .params = &.{
        .{ .name = "effective", .arg = .int_list, .labeled = true },
        .{ .name = "permitted", .arg = .int_list, .labeled = true },
        .{ .name = "inheritable", .arg = .int_list, .labeled = true },
    } },
    .linux_drop_bounding_capability = .{ .owner = .module, .module = "linux", .name = "drop_bounding_capability", .output = .unit, .effects = process, .params = &.{
        .{ .name = "capability", .arg = .int },
    } },
    .linux_set_ambient_capability = .{ .owner = .module, .module = "linux", .name = "set_ambient_capability", .output = .unit, .effects = process, .params = &.{
        .{ .name = "capability", .arg = .int },
        .{ .name = "enabled", .arg = .bool },
    } },
    .linux_set_securebits = .{ .owner = .module, .module = "linux", .name = "set_securebits", .output = .unit, .effects = process, .params = &.{
        .{ .name = "flags", .arg = .str_list },
    } },
    .linux_set_no_new_privs = .{ .owner = .module, .module = "linux", .name = "set_no_new_privs", .output = .unit, .effects = process, .worker_supported = true, .params = &.{} },
    .linux_set_keep_capabilities = .{ .owner = .module, .module = "linux", .name = "set_keep_capabilities", .output = .unit, .effects = process, .params = &.{
        .{ .name = "enabled", .arg = .bool },
    } },
    .linux_set_parent_death_signal = .{ .owner = .module, .module = "linux", .name = "set_parent_death_signal", .output = .unit, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "signal", .arg = .int },
    } },
    .linux_set_ptracer = .{ .owner = .module, .module = "linux", .name = "set_ptracer", .output = .unit, .effects = process, .params = &.{
        .{ .name = "pid", .arg = .int },
    } },
    .linux_write_device = .{ .owner = .module, .module = "linux", .name = "write_device", .output = .unit, .effects = process, .params = &.{
        .{ .name = "device", .arg = .path },
        .{ .name = "source", .arg = .path },
    } },
    .linux_read_device = .{ .owner = .module, .module = "linux", .name = "read_device", .output = .unit, .effects = process, .params = &.{
        .{ .name = "device", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "bytes", .arg = .int },
    } },
    .linux_uevent_stream = .{ .owner = .module, .module = "linux", .name = "uevent_stream", .output = .linux_uevent_stream, .effects = process, .params = &.{} },
    .linux_mount = .{ .owner = .module, .module = "linux", .name = "mount", .output = .unit, .effects = process, .params = &.{
        .{ .name = "source", .arg = .bytes },
        .{ .name = "target", .arg = .path },
        .{ .name = "fstype", .arg = .str, .optional = true },
        .{ .name = "options", .arg = .str_list, .optional = true },
    } },
    .linux_mount_all = .{ .owner = .module, .module = "linux", .name = "mount_all", .output = .unit, .effects = process, .params = &.{} },
    .linux_umount_all = .{ .owner = .module, .module = "linux", .name = "umount_all", .output = .unit, .effects = process, .params = &.{
        .{ .name = "types", .arg = .str_list, .optional = true },
    } },
    .linux_swapon_all = .{ .owner = .module, .module = "linux", .name = "swapon_all", .output = .unit, .effects = process, .params = &.{} },
    .linux_swapoff_all = .{ .owner = .module, .module = "linux", .name = "swapoff_all", .output = .unit, .effects = process, .params = &.{} },
    .linux_block_devices = .{ .owner = .module, .module = "linux", .name = "block_devices", .output = .linux_block_devices, .effects = process, .params = &.{} },
    .linux_sysctl_load_dirs = .{ .owner = .module, .module = "linux", .name = "sysctl_load_dirs", .output = .unit, .effects = process, .params = &.{
        .{ .name = "dirs", .arg = .path_list },
        .{ .name = "fallback", .arg = .path, .optional = true },
    } },
    .linux_rfkill_list = .{ .owner = .module, .module = "linux", .name = "rfkill_list", .output = .linux_rfkill_list, .effects = process, .params = &.{} },
    .linux_rfkill_block = .{ .owner = .module, .module = "linux", .name = "rfkill_block", .output = .unit, .effects = process, .params = &.{
        .{ .name = "id", .arg = .int },
    } },
    .linux_rfkill_unblock = .{ .owner = .module, .module = "linux", .name = "rfkill_unblock", .output = .unit, .effects = process, .params = &.{
        .{ .name = "id", .arg = .int },
    } },
    .linux_loop_attach = .{ .owner = .module, .module = "linux", .name = "loop_attach", .output = .path, .effects = process, .params = &.{
        .{ .name = "file", .arg = .path },
        .{ .name = "device", .arg = .path, .optional = true },
    } },
    .linux_loop_detach = .{ .owner = .module, .module = "linux", .name = "loop_detach", .output = .unit, .effects = process, .params = &.{
        .{ .name = "device", .arg = .path },
    } },
    .linux_loop_list = .{ .owner = .module, .module = "linux", .name = "loop_list", .output = .linux_loop_list, .effects = process, .params = &.{} },
    .linux_mkswap = .{ .owner = .module, .module = "linux", .name = "mkswap", .output = .unit, .effects = process, .params = &.{
        .{ .name = "device", .arg = .path },
    } },
    .linux_swapon = .{ .owner = .module, .module = "linux", .name = "swapon", .output = .unit, .effects = process, .params = &.{
        .{ .name = "device", .arg = .path },
        .{ .name = "priority", .arg = .int, .optional = true },
    } },
    .linux_swapoff = .{ .owner = .module, .module = "linux", .name = "swapoff", .output = .unit, .effects = process, .params = &.{
        .{ .name = "device", .arg = .path },
    } },
    .linux_blkid = .{ .owner = .module, .module = "linux", .name = "blkid", .output = .linux_blkid, .effects = process, .params = &.{
        .{ .name = "device", .arg = .path },
    } },
    .linux_fsck = .{ .owner = .module, .module = "linux", .name = "fsck", .output = .linux_fsck, .effects = process, .params = &.{
        .{ .name = "device", .arg = .path },
        .{ .name = "fstype", .arg = .str, .optional = true },
        .{ .name = "repair", .arg = .bool, .optional = true },
    } },
    .linux_storage_candidates = .{ .owner = .module, .module = "linux", .name = "storage_candidates", .output = .linux_storage_candidates, .effects = process, .params = &.{
        .{ .name = "sys_root", .arg = .optional_path, .optional = true },
        .{ .name = "dev_root", .arg = .optional_path, .optional = true },
    } },
    .linux_chroot = .{ .owner = .module, .module = "linux", .name = "chroot", .output = .unit, .effects = process, .params = &.{.{ .name = "path", .arg = .path }} },
    .linux_net_constants = .{ .owner = .module, .module = "linux", .name = "net_constants", .output = .linux_net_constants, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .linux_socket = .{ .owner = .module, .module = "linux", .name = "socket", .output = .int, .effects = descriptor_io, .params = &.{
        .{ .name = "family", .arg = .int },
        .{ .name = "kind", .arg = .int },
        .{ .name = "protocol", .arg = .int, .optional = true },
    } },
    .linux_bind = .{ .owner = .module, .module = "linux", .name = "bind", .output = .unit, .effects = descriptor_io, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "address", .arg = .socket_address } } },
    .linux_listen = .{ .owner = .module, .module = "linux", .name = "listen", .output = .unit, .effects = descriptor_io, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "backlog", .arg = .int, .optional = true } } },
    .linux_connect = .{ .owner = .module, .module = "linux", .name = "connect", .output = .unit, .effects = descriptor_io, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "address", .arg = .socket_address } } },
    .linux_sendto = .{ .owner = .module, .module = "linux", .name = "sendto", .output = .int, .effects = descriptor_io, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "data", .arg = .bytes },
        .{ .name = "address", .arg = .optional_socket_address, .optional = true },
        .{ .name = "flags", .arg = .int, .optional = true },
        .{ .name = "rights", .arg = .int_list, .optional = true },
        .{ .name = "credentials", .arg = .bool, .optional = true },
    } },
    .linux_shutdown = .{ .owner = .module, .module = "linux", .name = "shutdown", .output = .unit, .effects = process, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "how", .arg = .int } } },
    .linux_getsockname = .{ .owner = .module, .module = "linux", .name = "getsockname", .output = .linux_socket_address, .effects = process, .params = &.{.{ .name = "fd", .arg = .int }} },
    .linux_accept = .{ .owner = .module, .module = "linux", .name = "accept", .output = .linux_accepted_socket, .effects = descriptor_io, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "nonblock", .arg = .bool, .optional = true } } },
    .linux_run_confined = .{ .owner = .module, .module = "linux", .name = "run_confined", .output = .process_status, .failure = .process, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "command", .arg = .command },
        .{ .name = "read", .arg = .confinement_list, .optional = true },
        .{ .name = "write", .arg = .confinement_list, .optional = true },
        .{ .name = "tcp", .arg = .bool, .optional = true },
    } },
    .linux_run_in_namespaces = .{ .owner = .module, .module = "linux", .name = "run_in_namespaces", .output = .process_status, .failure = .process, .effects = process, .params = &.{
        .{ .name = "command", .arg = .command },
        .{ .name = "unshare", .arg = .str_list, .optional = true },
        .{ .name = "join", .arg = .path_list, .optional = true },
        .{ .name = "map_root_user", .arg = .bool, .optional = true },
        .{ .name = "propagation", .arg = .str, .optional = true },
        .{ .name = "mount_proc", .arg = .optional_path, .optional = true },
        .{ .name = "fork", .arg = .bool, .optional = true },
        .{ .name = "root", .arg = .optional_path, .optional = true },
        .{ .name = "cwd", .arg = .optional_path, .optional = true },
        .{ .name = "uid", .arg = .optional_int, .optional = true },
        .{ .name = "gid", .arg = .optional_int, .optional = true },
        .{ .name = "drop_groups", .arg = .bool, .optional = true },
    } },
    .unix_exec = .{ .owner = .module, .module = "unix", .name = "exec", .output = .unit, .effects = process, .params = &.{.{ .name = "command", .arg = .command }} },
    .unix_poll_fds = .{ .owner = .module, .module = "unix", .name = "poll_fds", .output = .poll_entries, .effects = descriptor_io, .worker_supported = true, .params = &.{.{ .name = "entries", .arg = .poll_entries }, .{ .name = "timeout", .arg = .optional_duration, .optional = true }} },
    .unix_listen_stream = .{ .owner = .module, .module = "unix", .name = "listen_stream", .output = .int, .effects = descriptor_io, .params = &.{.{ .name = "path", .arg = .path }} },
    .unix_accept_stream = .{ .owner = .module, .module = "unix", .name = "accept_stream", .output = .int, .effects = descriptor_io, .params = &.{ .{ .name = "fd", .arg = .int }, .{ .name = "timeout", .arg = .duration } } },
    .unix_connect_stream = .{ .owner = .module, .module = "unix", .name = "connect_stream", .output = .int, .effects = descriptor_io, .params = &.{ .{ .name = "path", .arg = .path }, .{ .name = "timeout", .arg = .duration } } },
    .unix_signal_setup = .{ .owner = .module, .module = "unix", .name = "signal_setup", .output = .unit, .effects = process, .params = &.{.{ .name = "signals", .arg = .str_list }} },
    .unix_take_signals = .{ .owner = .module, .module = "unix", .name = "take_signals", .output = .str_list, .effects = process, .params = &.{} },
    .unix_notify_close = .{ .owner = .module, .module = "unix", .name = "notify_close", .output = .unit, .effects = process, .params = &.{.{ .name = "fd", .arg = .int }} },
    .unix_spawn_process_group = .{ .owner = .module, .module = "unix", .name = "spawn_process_group", .output = .unix_child, .effects = process, .params = &.{.{ .name = "command", .arg = .command }, .{ .name = "notify", .arg = .bool, .optional = true }, .{ .name = "new_session", .arg = .bool, .optional = true }} },
    .unix_spawn_process_group_log = .{ .owner = .module, .module = "unix", .name = "spawn_process_group_log", .output = .unix_child, .effects = process, .params = &.{
        .{ .name = "command", .arg = .command },
        .{ .name = "log", .arg = .path },
        .{ .name = "notify", .arg = .bool, .optional = true },
        .{ .name = "stderr", .arg = .optional_path, .optional = true },
    } },
    .unix_spawn_logged_process_group = .{ .owner = .module, .module = "unix", .name = "spawn_logged_process_group", .output = .unix_logged, .effects = process, .params = &.{.{ .name = "command", .arg = .command }, .{ .name = "logger", .arg = .command }} },
    .unix_kill_process_group = .{ .owner = .module, .module = "unix", .name = "kill_process_group", .output = .unit, .effects = process, .params = &.{.{ .name = "pid", .arg = .int }, .{ .name = "signal", .arg = .str }} },
    .unix_reap_child_events = .{ .owner = .module, .module = "unix", .name = "reap_child_events", .output = .unix_child_events, .effects = process, .params = &.{} },
    .unix_pid1_setup = .{ .owner = .module, .module = "unix", .name = "pid1_setup", .output = .unit, .effects = process, .params = &.{
        .{ .name = "signals", .arg = .str_list },
        .{ .name = "subreaper", .arg = .bool, .optional = true },
        .{ .name = "allow_non_pid1", .arg = .bool, .optional = true },
    } },
    .unix_wait_pid1_event = .{ .owner = .module, .module = "unix", .name = "wait_pid1_event", .output = .unix_pid1_event, .effects = process, .params = &.{
        .{ .name = "timeout", .arg = .duration, .optional = true },
        .{ .name = "wake_fd", .arg = .optional_int, .optional = true },
    } },
    .unix_shutdown_process_groups = .{ .owner = .module, .module = "unix", .name = "shutdown_process_groups", .output = .unix_pid1_shutdown, .effects = process, .params = &.{
        .{ .name = "groups", .arg = .int_list },
        .{ .name = "term_timeout", .arg = .duration },
        .{ .name = "kill_timeout", .arg = .duration, .optional = true },
    } },
    .unix_spawn_with_tty = .{ .owner = .module, .module = "unix", .name = "spawn_with_tty", .output = .unix_child, .effects = process, .params = &.{ .{ .name = "command", .arg = .command }, .{ .name = "tty", .arg = .str } } },
    .unix_notify_ready = .{ .owner = .module, .module = "unix", .name = "notify_ready", .output = .bool, .effects = descriptor_io, .params = &.{.{ .name = "fd", .arg = .int }} },
    .unix_kill_all = .{ .owner = .module, .module = "unix", .name = "kill_all", .output = .unix_kill_all, .effects = process, .params = &.{ .{ .name = "name", .arg = .str }, .{ .name = "signal", .arg = .str, .optional = true } } },
    .unix_daemon_start = .{ .owner = .module, .module = "unix", .name = "daemon_start", .output = .optional_status, .effects = process, .params = &.{.{ .name = "command", .arg = .command }, .{ .name = "signals", .arg = .str_list }} },
    .unix_exec_env = .{ .owner = .module, .module = "unix", .name = "exec_env", .output = .unit, .effects = process, .params = &.{
        .{ .name = "command", .arg = .command },
        .{ .name = "environment", .arg = .exec_environment },
        .{ .name = "argv0", .arg = .optional_str, .optional = true },
        .{ .name = "block_signals", .arg = .str_list, .optional = true },
    } },
    .unix_dup_fd = .{ .owner = .module, .module = "unix", .name = "dup_fd", .output = .unit, .effects = process, .params = &.{
        .{ .name = "source", .arg = .int },
        .{ .name = "target", .arg = .int },
    } },
    .unix_poll_fd = .{ .owner = .module, .module = "unix", .name = "poll_fd", .output = .str_list, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "events", .arg = .str_list },
        .{ .name = "timeout_ms", .arg = .int, .optional = true },
    } },
    .unix_isatty = .{ .owner = .module, .module = "unix", .name = "isatty", .output = .bool, .fallible = false, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "fd", .arg = .int, .optional = true },
    } },
    .unix_tty = .{ .owner = .module, .module = "unix", .name = "tty", .output = .str, .effects = process, .params = &.{} },
    .unix_tty_attrs = .{ .owner = .module, .module = "unix", .name = "tty_attrs", .output = .tty_attrs, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int, .optional = true },
    } },
    .unix_cpu_features = .{ .owner = .module, .module = "unix", .name = "cpu_features", .output = .str_list, .fallible = false, .effects = process, .worker_supported = true, .params = &.{} },
    .unix_fadvise = .{ .owner = .module, .module = "unix", .name = "fadvise", .output = .unit, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "offset", .arg = .int },
        .{ .name = "length", .arg = .int },
        .{ .name = "advice", .arg = .str },
    } },
    .unix_load_average = .{ .owner = .module, .module = "unix", .name = "load_average", .output = .unix_load_average, .effects = process, .worker_supported = true, .params = &.{} },
    .unix_uptime_seconds = .{ .owner = .module, .module = "unix", .name = "uptime_seconds", .output = .int, .effects = process, .worker_supported = true, .params = &.{} },
    .unix_read_utmp = .{ .owner = .module, .module = "unix", .name = "read_utmp", .output = .unix_utmp_records, .effects = process, .params = &.{
        .{ .name = "path", .arg = .path, .optional = true },
    } },
    .unix_set_hostname = .{ .owner = .module, .module = "unix", .name = "set_hostname", .output = .unit, .effects = process, .params = &.{
        .{ .name = "hostname", .arg = .str },
    } },
    .unix_set_uid = .{ .owner = .module, .module = "unix", .name = "set_uid", .output = .unit, .effects = process, .params = &.{
        .{ .name = "uid", .arg = .int },
    } },
    .unix_set_gid = .{ .owner = .module, .module = "unix", .name = "set_gid", .output = .unit, .effects = process, .params = &.{
        .{ .name = "gid", .arg = .int },
    } },
    .unix_set_groups = .{ .owner = .module, .module = "unix", .name = "set_groups", .output = .unit, .effects = process, .params = &.{
        .{ .name = "groups", .arg = .int_list },
    } },
    .unix_set_resuid = .{ .owner = .module, .module = "unix", .name = "set_resuid", .output = .unit, .effects = process, .params = &.{
        .{ .name = "real", .arg = .optional_int, .labeled = true },
        .{ .name = "effective", .arg = .optional_int, .labeled = true },
        .{ .name = "saved", .arg = .optional_int, .labeled = true },
    } },
    .unix_set_resgid = .{ .owner = .module, .module = "unix", .name = "set_resgid", .output = .unit, .effects = process, .params = &.{
        .{ .name = "real", .arg = .optional_int, .labeled = true },
        .{ .name = "effective", .arg = .optional_int, .labeled = true },
        .{ .name = "saved", .arg = .optional_int, .labeled = true },
    } },
    .unix_set_credentials = .{ .owner = .module, .module = "unix", .name = "set_credentials", .output = .unit, .effects = process, .params = &.{
        .{ .name = "uid", .arg = .int, .labeled = true },
        .{ .name = "gid", .arg = .int, .labeled = true },
        .{ .name = "groups", .arg = .int_list, .labeled = true },
    } },
    .unix_duplicate_fd = .{ .owner = .module, .module = "unix", .name = "duplicate_fd", .output = .int, .effects = process, .params = &.{
        .{ .name = "source", .arg = .int },
        .{ .name = "min_fd", .arg = .int, .optional = true },
    } },
    .unix_set_fd_flags = .{ .owner = .module, .module = "unix", .name = "set_fd_flags", .output = .unit, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int },
        .{ .name = "flags", .arg = .str_list },
    } },
    .unix_open_pty = .{ .owner = .module, .module = "unix", .name = "open_pty", .output = .unix_pty, .effects = process, .params = &.{} },
    .unix_window_size = .{ .owner = .module, .module = "unix", .name = "window_size", .output = .unix_window_size, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int, .optional = true },
    } },
    .unix_set_window_size = .{ .owner = .module, .module = "unix", .name = "set_window_size", .output = .unit, .effects = process, .params = &.{
        .{ .name = "rows", .arg = .int },
        .{ .name = "cols", .arg = .int },
        .{ .name = "xpixel", .arg = .int, .optional = true },
        .{ .name = "ypixel", .arg = .int, .optional = true },
        .{ .name = "fd", .arg = .int, .optional = true },
    } },
    .unix_ttyname = .{ .owner = .module, .module = "unix", .name = "ttyname", .output = .str, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int, .optional = true },
    } },
    .unix_controlling_tty = .{ .owner = .module, .module = "unix", .name = "controlling_tty", .output = .str, .effects = process, .params = &.{} },
    .unix_foreground_group = .{ .owner = .module, .module = "unix", .name = "foreground_group", .output = .int, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int, .optional = true },
    } },
    .unix_set_foreground_group = .{ .owner = .module, .module = "unix", .name = "set_foreground_group", .output = .unit, .effects = process, .params = &.{
        .{ .name = "pgid", .arg = .int },
        .{ .name = "fd", .arg = .int, .optional = true },
    } },
    .unix_tty_session = .{ .owner = .module, .module = "unix", .name = "tty_session", .output = .int, .effects = process, .params = &.{
        .{ .name = "fd", .arg = .int, .optional = true },
    } },
    .unix_tty_table = .{ .owner = .module, .module = "unix", .name = "tty_table", .output = .unix_tty_table, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .unix_tty_mode = .{ .owner = .module, .module = "unix", .name = "tty_mode", .output = .tty_attrs, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "attrs", .arg = .record },
        .{ .name = "mode", .arg = .str },
    } },
    .unix_set_tty_attrs = .{ .owner = .module, .module = "unix", .name = "set_tty_attrs", .output = .unit, .effects = process, .params = &.{
        .{ .name = "attrs", .arg = .record },
        .{ .name = "fd", .arg = .int, .optional = true },
        .{ .name = "when", .arg = .str, .optional = true },
    } },
    .io_flush_stderr = .{ .owner = .module, .module = "io", .name = "flush_stderr", .output = .unit, .effects = &.{.io}, .worker_supported = true, .params = &.{} },
    .regex_replace = .{ .owner = .regex_method, .module = "Regex", .name = "replace", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "text", .arg = .str },
        .{ .name = "with", .arg = .str, .labeled = true },
    } },
    .system_long_double_precision = .{ .owner = .module, .module = "system", .name = "long_double_precision", .output = .int, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .bytes_repeat = .{ .owner = .bytes_method, .module = "Bytes", .name = "repeat", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "count", .arg = .int }} },
    .bytes_chunks = .{ .owner = .bytes_method, .module = "Bytes", .name = "chunks", .output = .bytes_list, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "size", .arg = .int },
    } },
    .bytes_decode_lossy = .{ .owner = .bytes_method, .module = "Bytes", .name = "decode_lossy", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .bytes_hex = .{ .owner = .bytes_method, .module = "Bytes", .name = "hex", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .bytes_lower = .{ .owner = .bytes_method, .module = "Bytes", .name = "lower", .output = .bytes, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .bytes_base32 = .{ .owner = .bytes_method, .module = "Bytes", .name = "base32", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .bytes_dump = .{ .owner = .bytes_method, .module = "Bytes", .name = "dump", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "format", .arg = .str, .optional = true }} },
    .bytes_split = .{ .owner = .bytes_method, .module = "Bytes", .name = "split", .output = .bytes_list, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "separator", .arg = .bytes },
    } },
    .bytes_zero = .{ .owner = .module, .module = "bytes", .name = "zero", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "length", .arg = .int },
    } },
    .bytes_unpack_float = .{ .owner = .module, .module = "bytes", .name = "unpack_float", .output = .float, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
        .{ .name = "offset", .arg = .int },
        .{ .name = "format", .arg = .str },
        .{ .name = "endian", .arg = .str },
    } },
    .float_abs = .{ .owner = .float_method, .module = "Float", .name = "abs", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_floor = .{ .owner = .float_method, .module = "Float", .name = "floor", .output = .int, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_log = .{ .owner = .float_method, .module = "Float", .name = "log", .output = .float, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "base", .arg = .float },
    } },
    .process_signal_action = .{ .owner = .module, .module = "process", .name = "signal_action", .output = .str, .effects = process, .params = &.{
        .{ .name = "signal", .arg = .str },
    } },
    .process_set_signal_action = .{ .owner = .module, .module = "process", .name = "set_signal_action", .output = .unit, .effects = process, .params = &.{
        .{ .name = "signal", .arg = .str },
        .{ .name = "action", .arg = .str },
    } },
    .regex_find_bytes = .{ .owner = .module, .module = "regex", .name = "find_bytes", .output = .regex_matches, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "pattern", .arg = .str },
        .{ .name = "input", .arg = .bytes },
        .{ .name = "extended", .arg = .bool, .optional = true },
        .{ .name = "ignore_case", .arg = .bool, .optional = true },
    } },
    .regex_compile = .{ .owner = .module, .module = "regex", .name = "compile", .output = .regex, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "pattern", .arg = .str },
    } },
    .regex_find = .{ .owner = .regex_method, .module = "Regex", .name = "find", .output = .regex_found, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "text", .arg = .str },
    } },
    .regex_captures_bytes = .{ .owner = .module, .module = "regex", .name = "captures_bytes", .output = .regex_captures, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "pattern", .arg = .str },
        .{ .name = "input", .arg = .bytes },
        .{ .name = "offset", .arg = .int, .optional = true },
        .{ .name = "extended", .arg = .bool, .optional = true },
        .{ .name = "ignore_case", .arg = .bool, .optional = true },
    } },
    .regex_captures_host_bytes = .{ .owner = .module, .module = "regex", .name = "captures_host_bytes", .output = .regex_captures, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "pattern", .arg = .str },
        .{ .name = "input", .arg = .bytes },
        .{ .name = "offset", .arg = .int, .optional = true },
        .{ .name = "extended", .arg = .bool, .optional = true },
        .{ .name = "ignore_case", .arg = .bool, .optional = true },
    } },
    .time_format = .{ .owner = .module, .module = "time", .name = "format", .output = .str, .effects = &.{.time}, .worker_supported = true, .params = &.{
        .{ .name = "epoch_ns", .arg = .int },
        .{ .name = "format", .arg = .str },
        .{ .name = "utc", .arg = .bool, .optional = true },
    } },
    .time_format_ms = .{ .owner = .module, .module = "time", .name = "format_ms", .output = .str, .effects = &.{.time}, .worker_supported = true, .params = &.{
        .{ .name = "epoch_ms", .arg = .int },
        .{ .name = "format", .arg = .str },
        .{ .name = "utc", .arg = .bool, .optional = true },
    } },
    .time_monotonic = .{ .owner = .module, .module = "time", .name = "monotonic", .output = .int, .effects = &.{.time}, .worker_supported = true, .params = &.{} },
    .time_boottime = .{ .owner = .module, .module = "time", .name = "boottime", .output = .int, .effects = &.{.time}, .worker_supported = true, .params = &.{} },
    .time_clock_resolution = .{ .owner = .module, .module = "time", .name = "clock_resolution", .output = .int, .effects = &.{.time}, .worker_supported = true, .params = &.{} },
    .tui_reset = .{ .owner = .module, .module = "tui", .name = "reset", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_bold = .{ .owner = .module, .module = "tui", .name = "bold", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_dim = .{ .owner = .module, .module = "tui", .name = "dim", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_red = .{ .owner = .module, .module = "tui", .name = "red", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_green = .{ .owner = .module, .module = "tui", .name = "green", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_yellow = .{ .owner = .module, .module = "tui", .name = "yellow", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_blue = .{ .owner = .module, .module = "tui", .name = "blue", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_magenta = .{ .owner = .module, .module = "tui", .name = "magenta", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_cyan = .{ .owner = .module, .module = "tui", .name = "cyan", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_white = .{ .owner = .module, .module = "tui", .name = "white", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_gray = .{ .owner = .module, .module = "tui", .name = "gray", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_clear = .{ .owner = .module, .module = "tui", .name = "clear", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_home = .{ .owner = .module, .module = "tui", .name = "home", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_erase_line = .{ .owner = .module, .module = "tui", .name = "erase_line", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_hide_cursor = .{ .owner = .module, .module = "tui", .name = "hide_cursor", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_show_cursor = .{ .owner = .module, .module = "tui", .name = "show_cursor", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .tui_left_pad = .{ .owner = .module, .module = "tui", .name = "left_pad", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "text", .arg = .str }, .{ .name = "width", .arg = .int } } },
    .tui_right_pad = .{ .owner = .module, .module = "tui", .name = "right_pad", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "text", .arg = .str }, .{ .name = "width", .arg = .int } } },
    .tui_read_secret = .{ .owner = .module, .module = "tui", .name = "read_secret", .output = .str, .effects = &.{.io}, .params = &.{.{ .name = "prompt", .arg = .str }} },
    .tui_safe_single_line = .{ .owner = .module, .module = "tui", .name = "safe_single_line", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .tui_cell_width = .{ .owner = .module, .module = "tui", .name = "cell_width", .output = .int, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .tui_cell_clip = .{ .owner = .module, .module = "tui", .name = "cell_clip", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "text", .arg = .str }, .{ .name = "width", .arg = .int } } },
    .tui_cell_slice = .{ .owner = .module, .module = "tui", .name = "cell_slice", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "text", .arg = .str }, .{ .name = "start", .arg = .int }, .{ .name = "width", .arg = .int } } },
    .tui_cell_left_pad = .{ .owner = .module, .module = "tui", .name = "cell_left_pad", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "text", .arg = .str }, .{ .name = "width", .arg = .int } } },
    .tui_cell_right_pad = .{ .owner = .module, .module = "tui", .name = "cell_right_pad", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "text", .arg = .str }, .{ .name = "width", .arg = .int } } },
    .process_signals = .{ .owner = .module, .module = "process", .name = "signals", .output = .signals, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .process_parent_pid = .{ .owner = .module, .module = "process", .name = "parent_pid", .output = .int, .effects = process, .worker_supported = true, .params = &.{} },
    .process_group_id = .{ .owner = .module, .module = "process", .name = "group_id", .output = .int, .effects = process, .worker_supported = true, .params = &.{.{ .name = "pid", .arg = .int, .optional = true }} },
    .process_set_group_id = .{ .owner = .module, .module = "process", .name = "set_group_id", .output = .unit, .effects = process, .params = &.{
        .{ .name = "pid", .arg = .int },
        .{ .name = "pgid", .arg = .int },
    } },
    .process_session_id = .{ .owner = .module, .module = "process", .name = "session_id", .output = .int, .effects = process, .worker_supported = true, .params = &.{.{ .name = "pid", .arg = .int, .optional = true }} },
    .process_new_session = .{ .owner = .module, .module = "process", .name = "new_session", .output = .int, .effects = process, .params = &.{} },
    .process_capture = .{ .owner = .module, .module = "process", .name = "capture", .output = .process_captured, .failure = .process, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "command", .arg = .command },
        .{ .name = "max_output", .arg = .int, .optional = true },
        .{ .name = "address_space", .arg = .optional_int, .optional = true },
    } },
    .process_spawn_duplex = .{ .owner = .module, .module = "process", .name = "spawn_duplex", .output = .process_handle, .failure = .process, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "command", .arg = .command },
        .{ .name = "lifetime", .arg = .duration },
    } },
    .duplex_write_stdin = .{ .owner = .process_handle_method, .module = "ProcessHandle", .name = "write_stdin", .output = .int, .failure = .process, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "bytes", .arg = .bytes },
        .{ .name = "timeout", .arg = .duration, .optional = true },
    } },
    .duplex_close_stdin = .{ .owner = .process_handle_method, .module = "ProcessHandle", .name = "close_stdin", .output = .unit, .failure = .process, .effects = process, .worker_supported = true, .params = &.{} },
    .duplex_read_stdout = .{ .owner = .process_handle_method, .module = "ProcessHandle", .name = "read_stdout", .output = .optional_bytes, .failure = .process, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "max_bytes", .arg = .int },
        .{ .name = "timeout", .arg = .duration, .optional = true },
    } },
    .duplex_read_stderr = .{ .owner = .process_handle_method, .module = "ProcessHandle", .name = "read_stderr", .output = .optional_bytes, .failure = .process, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "max_bytes", .arg = .int },
        .{ .name = "timeout", .arg = .duration, .optional = true },
    } },
    .duplex_read_stdout_line = .{ .owner = .process_handle_method, .module = "ProcessHandle", .name = "read_stdout_line", .output = .optional_bytes, .failure = .process, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "max_bytes", .arg = .int },
        .{ .name = "timeout", .arg = .duration, .optional = true },
    } },
    // The plan is built first, as `process.command_argv` does it.
    .fs_root_command = .{ .owner = .root_method, .module = "FsRoot", .name = "command", .output = .command, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "command", .arg = .command }} },
    .process_with_credentials = .{ .owner = .module, .module = "process", .name = "with_credentials", .output = .command, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "command", .arg = .command },
        .{ .name = "uid", .arg = .int, .labeled = true },
        .{ .name = "gid", .arg = .int, .labeled = true },
        .{ .name = "groups", .arg = .int_list, .labeled = true },
    } },
    .process_spawn = .{ .owner = .module, .module = "process", .name = "spawn", .output = .process_spawned, .effects = process, .params = &.{
        .{ .name = "command", .arg = .command },
        .{ .name = "umask", .arg = .int, .optional = true },
    } },
    .process_set_priority = .{ .owner = .module, .module = "process", .name = "set_priority", .output = .unit, .effects = process, .worker_supported = true, .params = &.{
        .{ .name = "pid", .arg = .int },
        .{ .name = "value", .arg = .int },
        .{ .name = "which", .arg = .str, .optional = true },
    } },
    .process_priority = .{ .owner = .module, .module = "process", .name = "priority", .output = .int, .effects = process, .worker_supported = true, .params = &.{ .{ .name = "pid", .arg = .int, .optional = true }, .{ .name = "which", .arg = .str, .optional = true } } },
    .process_nice = .{ .owner = .module, .module = "process", .name = "nice", .output = .int, .effects = process, .worker_supported = true, .params = &.{.{ .name = "increment", .arg = .int }} },
    .io_write_stderr_bytes = .{ .owner = .module, .module = "io", .name = "write_stderr_bytes", .output = .unit, .effects = &.{.io}, .worker_supported = true, .params = &.{.{ .name = "data", .arg = .bytes }} },
    .system_locale_numeric_info = .{ .owner = .module, .module = "system", .name = "locale_numeric_info", .output = .locale_numeric, .effects = &.{.env}, .params = &.{.{ .name = "name", .arg = .str }} },
    .system_locale_time_info = .{ .owner = .module, .module = "system", .name = "locale_time_info", .output = .locale_time, .effects = &.{.env}, .params = &.{.{ .name = "name", .arg = .str }} },
    .system_parse_long_double = .{ .owner = .module, .module = "system", .name = "parse_long_double", .output = .long_double_parsed, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .system_format_long_double = .{ .owner = .module, .module = "system", .name = "format_long_double", .output = .long_double_formatted, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "text", .arg = .str },
        .{ .name = "conversion", .arg = .str },
        .{ .name = "precision", .arg = .optional_int, .optional = true },
        .{ .name = "alternate", .arg = .bool, .optional = true },
    } },
    .process_rlimit = .{ .owner = .module, .module = "process", .name = "rlimit", .output = .rlimit, .effects = process, .worker_supported = true, .params = &.{ .{ .name = "resource", .arg = .str }, .{ .name = "pid", .arg = .int, .optional = true } } },
    .process_rlimits = .{ .owner = .module, .module = "process", .name = "rlimits", .output = .rlimits, .effects = process, .worker_supported = true, .params = &.{.{ .name = "pid", .arg = .int, .optional = true }} },
    .process_set_rlimit = .{ .owner = .module, .module = "process", .name = "set_rlimit", .output = .unit, .effects = process, .params = &.{
        .{ .name = "resource", .arg = .str },
        .{ .name = "soft", .arg = .optional_int, .optional = true },
        .{ .name = "hard", .arg = .optional_int, .optional = true },
        .{ .name = "pid", .arg = .int, .optional = true },
    } },
    .process_list = .{ .owner = .module, .module = "process", .name = "list", .output = .process_list, .effects = process, .worker_supported = true, .params = &.{} },
    .process_threads = .{ .owner = .module, .module = "process", .name = "threads", .output = .process_threads, .effects = process, .params = &.{.{ .name = "pid", .arg = .int, .optional = true }} },
    .process_stats = .{ .owner = .module, .module = "process", .name = "stats", .output = .process_stats, .effects = process, .worker_supported = true, .params = &.{.{ .name = "pid", .arg = .int }} },
    .process_port = .{ .owner = .module, .module = "process", .name = "port", .output = .process_ports, .effects = process, .params = &.{.{ .name = "port", .arg = .int }} },
    .process_ports = .{ .owner = .module, .module = "process", .name = "ports", .output = .process_ports, .effects = process, .params = &.{.{ .name = "pid", .arg = .int, .optional = true }} },
    .process_affinity = .{ .owner = .module, .module = "process", .name = "affinity", .output = .int_list, .effects = process, .worker_supported = true, .params = &.{.{ .name = "pid", .arg = .int, .optional = true }} },
    .process_set_affinity = .{ .owner = .module, .module = "process", .name = "set_affinity", .output = .unit, .effects = process, .worker_supported = true, .params = &.{ .{ .name = "pid", .arg = .int }, .{ .name = "cpus", .arg = .int_list } } },
    .process_scheduler = .{ .owner = .module, .module = "process", .name = "scheduler", .output = .process_scheduler, .effects = process, .worker_supported = true, .params = &.{.{ .name = "pid", .arg = .int, .optional = true }} },
    .process_set_scheduler = .{ .owner = .module, .module = "process", .name = "set_scheduler", .output = .unit, .effects = process, .params = &.{
        .{ .name = "pid", .arg = .int },
        .{ .name = "policy", .arg = .str },
        .{ .name = "priority", .arg = .int, .optional = true },
        .{ .name = "reset_on_fork", .arg = .bool, .optional = true },
        .{ .name = "runtime_ns", .arg = .int, .optional = true },
        .{ .name = "deadline_ns", .arg = .int, .optional = true },
        .{ .name = "period_ns", .arg = .int, .optional = true },
    } },
    .process_scheduler_priorities = .{ .owner = .module, .module = "process", .name = "scheduler_priorities", .output = .process_scheduler_range, .effects = process, .worker_supported = true, .params = &.{.{ .name = "policy", .arg = .str }} },
    .process_io_priority = .{ .owner = .module, .module = "process", .name = "io_priority", .output = .process_io_priority, .effects = process, .worker_supported = true, .params = &.{ .{ .name = "who", .arg = .int, .optional = true }, .{ .name = "which", .arg = .str, .optional = true } } },
    .process_set_io_priority = .{ .owner = .module, .module = "process", .name = "set_io_priority", .output = .unit, .effects = process, .params = &.{
        .{ .name = "who", .arg = .int },
        .{ .name = "class", .arg = .str },
        .{ .name = "level", .arg = .int, .optional = true },
        .{ .name = "which", .arg = .str, .optional = true },
    } },
    .env_list = .{ .owner = .module, .module = "env", .name = "list", .output = .env_list, .effects = &.{.env}, .worker_supported = true, .params = &.{} },
    .env_path = .{ .owner = .module, .module = "env", .name = "path", .output = .path, .effects = &.{.env}, .worker_supported = true, .params = &.{ .{ .name = "name", .arg = .str }, .{ .name = "fallback", .arg = .path, .optional = true } } },
    .env_path_entries = .{ .owner = .module, .module = "env", .name = "path_entries", .output = .env_path_entries, .effects = &.{.env}, .worker_supported = true, .params = &.{.{ .name = "name", .arg = .str }} },
    .env_path_list = .{ .owner = .module, .module = "env", .name = "path_list", .output = .path_list, .effects = &.{.env}, .worker_supported = true, .params = &.{.{ .name = "name", .arg = .str }} },
    .cli_tokens = .{ .owner = .module, .module = "cli", .name = "tokens", .output = .cli_tokens, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "argv", .arg = .str_list }, .{ .name = "value_flags", .arg = .str_list, .optional = true } } },
    .utils_cache = .{ .owner = .module, .module = "utils", .name = "cache", .output = .any, .fallible = false, .impure = true, .effects = &.{}, .params = &.{ .{ .name = "fn", .arg = .any }, .{ .name = "args", .arg = .any_list, .optional = true } } },
    .cli_usage = .{ .owner = .module, .module = "cli", .name = "usage", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "schema", .arg = .record }, .{ .name = "command", .arg = .str, .optional = true } } },
    .time_duration_compact = .{ .owner = .module, .module = "time", .name = "duration_compact", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "seconds", .arg = .int }} },
    .fs_children = .{ .owner = .module, .module = "fs", .name = "children", .output = .directory_entries, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "stat", .arg = .bool, .optional = true },
        .{ .name = "ordered", .arg = .bool, .optional = true },
    } },
    .process_argv_words = .{ .owner = .module, .module = "process", .name = "argv_words", .output = .str_list, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .path_ext = .{ .owner = .path_method, .module = "Path", .name = "ext", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .path_ext_or = .{ .owner = .path_method, .module = "Path", .name = "ext_or", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "fallback", .arg = .str }} },
    .path_with_ext = .{ .owner = .path_method, .module = "Path", .name = "with_ext", .output = .path, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "ext", .arg = .str }} },
    .fs_files = .{ .owner = .module, .module = "fs", .name = "files", .output = .directory_entries, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "gitignore", .arg = .bool, .optional = true },
        .{ .name = "stat", .arg = .bool, .optional = true },
        .{ .name = "exts", .arg = .str_list, .optional = true },
        .{ .name = "hidden", .arg = .bool, .optional = true },
    } },
    .fs_dirs = .{ .owner = .module, .module = "fs", .name = "dirs", .output = .directory_entries, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "gitignore", .arg = .bool, .optional = true },
        .{ .name = "stat", .arg = .bool, .optional = true },
        .{ .name = "hidden", .arg = .bool, .optional = true },
    } },
    .fs_install_as = .{ .owner = .module, .module = "fs", .name = "install_as", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "mode", .arg = .int },
        .{ .name = "owner", .arg = .user_record },
        .{ .name = "group", .arg = .group_record },
        .{ .name = "parents", .arg = .bool, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .fs_remove_manifest = .{ .owner = .module, .module = "fs", .name = "remove_manifest", .output = .removed_manifest, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "root", .arg = .path },
        .{ .name = "manifest", .arg = .path_list },
        .{ .name = "missing_ok", .arg = .bool, .optional = true },
        .{ .name = "prune_dirs", .arg = .bool, .optional = true },
    } },
    .fs_user_root = .{ .owner = .module, .module = "fs", .name = "user_root", .output = .fs_root, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "kind", .arg = .str }} },
    .fs_project_root = .{ .owner = .module, .module = "fs", .name = "project_root", .output = .fs_root, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "kind", .arg = .str },
        .{ .name = "qualifier", .arg = .str },
        .{ .name = "organization", .arg = .str },
        .{ .name = "application", .arg = .str },
    } },
    .fs_scan = .{ .owner = .module, .module = "fs", .name = "scan", .output = .fs_tree, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "exclude", .arg = .path_list, .optional = true },
    } },
    .fs_remove_scanned = .{ .owner = .module, .module = "fs", .name = "remove_scanned", .output = .tree_removed, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "tree", .arg = .fs_tree },
        .{ .name = "nodes", .arg = .int_list },
    } },
    .tree_nodes = .{ .owner = .tree_method, .module = "FsTree", .name = "nodes", .output = .tree_nodes, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "ids", .arg = .int_list }} },
    .tree_children = .{ .owner = .tree_method, .module = "FsTree", .name = "children", .output = .int_list, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "id", .arg = .int },
        .{ .name = "by", .arg = .str },
        .{ .name = "filter", .arg = .str, .optional = true },
    } },
    .tree_ancestors = .{ .owner = .tree_method, .module = "FsTree", .name = "ancestors", .output = .int_list, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "id", .arg = .int }} },
    .tree_removal = .{ .owner = .tree_method, .module = "FsTree", .name = "removal", .output = .tree_removal, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "ids", .arg = .int_list }} },
    .tree_summary = .{ .owner = .tree_method, .module = "FsTree", .name = "summary", .output = .tree_summary, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .fs_discover = .{ .owner = .module, .module = "fs", .name = "discover", .output = .found_entries, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "names", .arg = .str_list },
        .{ .name = "skip", .arg = .str_list, .optional = true },
        .{ .name = "keep", .arg = .str_list, .optional = true },
        .{ .name = "one_file_system", .arg = .bool, .optional = true },
    } },
    .fs_tree_is_stale = .{ .owner = .module, .module = "fs", .name = "tree_is_stale", .output = .bool, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "before_ns", .arg = .int },
        .{ .name = "uid", .arg = .int },
        .{ .name = "without", .arg = .str_list, .optional = true },
    } },
    .fs_walk = .{ .owner = .module, .module = "fs", .name = "walk", .output = .directory_entries, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "gitignore", .arg = .bool, .optional = true },
        .{ .name = "stat", .arg = .bool, .optional = true },
        .{ .name = "hidden", .arg = .bool, .optional = true },
    } },
    .status_usage = .{ .owner = .status_method, .module = "ProcessStatus", .name = "usage", .output = .child_usage, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .status_signal_number = .{ .owner = .status_method, .module = "ProcessStatus", .name = "signal_number", .output = .int, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .fs_set_times = .{ .owner = .module, .module = "fs", .name = "set_times", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "atime_ns", .arg = .optional_int, .optional = true },
        .{ .name = "mtime_ns", .arg = .optional_int, .optional = true },
        .{ .name = "atime_now", .arg = .bool, .optional = true },
        .{ .name = "mtime_now", .arg = .bool, .optional = true },
        .{ .name = "follow_symlinks", .arg = .bool, .optional = true },
        .{ .name = "atime_sec", .arg = .optional_int, .optional = true },
        .{ .name = "atime_nsec", .arg = .optional_int, .optional = true },
        .{ .name = "mtime_sec", .arg = .optional_int, .optional = true },
        .{ .name = "mtime_nsec", .arg = .optional_int, .optional = true },
    } },
    .time_to_calendar = .{ .owner = .module, .module = "time", .name = "to_calendar", .output = .calendar, .effects = &.{.time}, .worker_supported = true, .params = &.{
        .{ .name = "epoch_ns", .arg = .int },
        .{ .name = "utc", .arg = .bool, .optional = true },
    } },
    .time_to_calendar_ms = .{ .owner = .module, .module = "time", .name = "to_calendar_ms", .output = .calendar, .effects = &.{.time}, .worker_supported = true, .params = &.{
        .{ .name = "epoch_ms", .arg = .int },
        .{ .name = "utc", .arg = .bool, .optional = true },
    } },
    .crypto_hmac_sha256 = .{ .owner = .module, .module = "crypto", .name = "hmac_sha256", .output = .digest, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "key", .arg = .bytes },
        .{ .name = "message", .arg = .bytes },
    } },
    .crypto_hmac_sha256_verify = .{ .owner = .module, .module = "crypto", .name = "hmac_sha256_verify", .output = .bool, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "key", .arg = .bytes },
        .{ .name = "message", .arg = .bytes },
        .{ .name = "tag", .arg = .bytes },
    } },
    .crypto_pbkdf2_hmac_sha256 = .{ .owner = .module, .module = "crypto", .name = "pbkdf2_hmac_sha256", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "password", .arg = .bytes },
        .{ .name = "salt", .arg = .bytes },
        .{ .name = "iterations", .arg = .int },
        .{ .name = "length", .arg = .int },
    } },
    .random_secure_bytes = .{ .owner = .module, .module = "random", .name = "secure_bytes", .output = .bytes, .effects = &.{.env}, .worker_supported = true, .params = &.{
        .{ .name = "count", .arg = .int },
    } },
    .crypto_ed25519_verify = .{ .owner = .module, .module = "crypto", .name = "ed25519_verify", .output = .bool, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "message", .arg = .bytes },
        .{ .name = "public_key", .arg = .bytes },
        .{ .name = "signature", .arg = .bytes },
    } },
    .env_bool = .{ .owner = .module, .module = "env", .name = "bool", .output = .bool, .effects = &.{.env}, .worker_supported = true, .params = &.{
        .{ .name = "name", .arg = .str },
        .{ .name = "fallback", .arg = .bool, .optional = true },
    } },
    .dns_lookup = .{ .owner = .module, .module = "dns", .name = "lookup", .output = .dns_records, .effects = net, .worker_supported = true, .params = &.{
        .{ .name = "name", .arg = .str },
        .{ .name = "record", .arg = .str, .optional = true },
        .{ .name = "server", .arg = .str, .optional = true },
        .{ .name = "timeout", .arg = .duration, .optional = true },
    } },
    .dns_resolve_host = .{ .owner = .module, .module = "dns", .name = "resolve_host", .output = .dns_hosts, .effects = net, .worker_supported = true, .params = &.{
        .{ .name = "name", .arg = .str },
        .{ .name = "family", .arg = .str, .optional = true },
    } },
    .dns_reverse = .{ .owner = .module, .module = "dns", .name = "reverse", .output = .str_list, .effects = net, .worker_supported = true, .params = &.{
        .{ .name = "addr", .arg = .str },
    } },
    .dns_nameservers = .{ .owner = .module, .module = "dns", .name = "nameservers", .output = .str_list, .effects = net, .worker_supported = true, .params = &.{} },
    .compression_transform = .{ .owner = .module, .module = "compression", .name = "transform", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .optional_path, .optional = true },
        .{ .name = "destination", .arg = .optional_path, .optional = true },
        .{ .name = "format", .arg = .str, .optional = true },
        .{ .name = "decode", .arg = .bool, .optional = true },
        .{ .name = "level", .arg = .int, .optional = true },
        .{ .name = "test", .arg = .bool, .optional = true },
        .{ .name = "metadata", .arg = .bool, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
        .{ .name = "pass_through", .arg = .bool, .optional = true },
    } },
    .compression_gzip_name = .{ .owner = .module, .module = "compression", .name = "gzip_name", .output = .optional_path, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
    } },
    .archive_compress = .{ .owner = .module, .module = "archive", .name = "compress", .output = .unit, .failure = .archive, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "format", .arg = .archive_compression, .optional = true },
        .{ .name = "level", .arg = .optional_int, .optional = true },
        .{ .name = "collision", .arg = .archive_collision, .optional = true },
    } },
    .archive_decompress = .{ .owner = .module, .module = "archive", .name = "decompress", .output = .unit, .failure = .archive, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "format", .arg = .archive_compression, .optional = true },
        .{ .name = "collision", .arg = .archive_collision, .optional = true },
    } },
    .archive_decompress_bytes = .{ .owner = .module, .module = "archive", .name = "decompress_bytes", .output = .bytes, .failure = .archive, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "format", .arg = .archive_compression, .optional = true },
        .{ .name = "max_bytes", .arg = .optional_uint, .optional = true },
    } },
    .bytes_write_at = .{ .owner = .module, .module = "bytes", .name = "write_at", .output = .int, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "offset", .arg = .int },
        .{ .name = "data", .arg = .bytes },
        .{ .name = "create", .arg = .bool, .optional = true },
        .{ .name = "regular", .arg = .bool, .optional = true },
    } },
    .archive_list = .{ .owner = .module, .module = "archive", .name = "list", .output = .archive_entries, .failure = .archive, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .archive_source },
        .{ .name = "format", .arg = .archive_format },
        .{ .name = "compression", .arg = .archive_compression, .optional = true },
        .{ .name = "members", .arg = .path_list, .optional = true },
        .{ .name = "max_output", .arg = .optional_uint, .optional = true },
        .{ .name = "max_entry", .arg = .optional_uint, .optional = true },
        .{ .name = "max_entries", .arg = .optional_uint, .optional = true },
    } },
    .archive_create = .{ .owner = .module, .module = "archive", .name = "create", .output = .unit, .failure = .archive, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "dest", .arg = .path },
        .{ .name = "root", .arg = .path },
        .{ .name = "entries", .arg = .path_list },
        .{ .name = "format", .arg = .archive_format },
        .{ .name = "compression", .arg = .archive_compression, .optional = true },
        .{ .name = "level", .arg = .optional_int, .optional = true },
        .{ .name = "collision", .arg = .archive_collision, .optional = true },
    } },
    .archive_extract = .{ .owner = .module, .module = "archive", .name = "extract", .output = .unit, .failure = .archive, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .archive_source },
        .{ .name = "dest", .arg = .path },
        .{ .name = "format", .arg = .archive_format },
        .{ .name = "compression", .arg = .archive_compression, .optional = true },
        .{ .name = "members", .arg = .path_list, .optional = true },
        .{ .name = "strip_components", .arg = .uint, .optional = true },
        .{ .name = "collision", .arg = .archive_collision, .optional = true },
        .{ .name = "links", .arg = .archive_links, .optional = true },
        .{ .name = "special", .arg = .archive_special, .optional = true },
        .{ .name = "modes", .arg = .archive_modes, .optional = true },
        .{ .name = "ownership", .arg = .archive_ownership, .optional = true },
        .{ .name = "max_output", .arg = .optional_uint, .optional = true },
        .{ .name = "max_entry", .arg = .optional_uint, .optional = true },
        .{ .name = "max_entries", .arg = .optional_uint, .optional = true },
    } },
    .root_extract = .{ .owner = .root_method, .module = "FsRoot", .name = "extract", .output = .unit, .failure = .archive, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .archive_source },
        .{ .name = "dest", .arg = .rel_path },
        .{ .name = "format", .arg = .archive_format },
        .{ .name = "compression", .arg = .archive_compression, .optional = true },
        .{ .name = "members", .arg = .path_list, .optional = true },
        .{ .name = "strip_components", .arg = .uint, .optional = true },
        .{ .name = "collision", .arg = .archive_collision, .optional = true },
        .{ .name = "links", .arg = .archive_links, .optional = true },
        .{ .name = "special", .arg = .archive_special, .optional = true },
        .{ .name = "modes", .arg = .archive_modes, .optional = true },
        .{ .name = "ownership", .arg = .archive_ownership, .optional = true },
        .{ .name = "max_output", .arg = .optional_uint, .optional = true },
        .{ .name = "max_entry", .arg = .optional_uint, .optional = true },
        .{ .name = "max_entries", .arg = .optional_uint, .optional = true },
    } },
    .net_validate_root_bundle = .{ .owner = .module, .module = "net", .name = "validate_root_bundle", .output = .unit, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "pem", .arg = .bytes }} },
    .time_seconds = .{ .owner = .module, .module = "time", .name = "seconds", .output = .duration, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "seconds", .arg = .int }} },
    .time_measure = .{ .owner = .module, .module = "time", .name = "measure", .output = .measured_command, .effects = &.{.time}, .params = &.{
        .{ .name = "command", .arg = .command },
        .{ .name = "quiet", .arg = .bool, .optional = true },
    } },
    .ssh_connect = .{ .owner = .module, .module = "ssh", .name = "connect", .output = .ssh_session, .failure = .ssh, .impure = true, .effects = ssh_io, .worker_supported = true, .params = &.{.{ .name = "options", .arg = .record }} },
    .ssh_connect_all = .{ .owner = .module, .module = "ssh", .name = "connect_all", .output = .ssh_sessions, .failure = .ssh, .impure = true, .effects = ssh_io, .worker_supported = true, .params = &.{.{ .name = "options", .arg = .record }} },
    .ssh_info = .{ .owner = .module, .module = "ssh", .name = "info", .output = .ssh_info, .failure = .ssh, .impure = true, .effects = ssh_io, .worker_supported = true, .params = &.{.{ .name = "session", .arg = .ssh_session }} },
    .ssh_close = .{ .owner = .module, .module = "ssh", .name = "close", .output = .unit, .failure = .ssh, .impure = true, .effects = ssh_io, .worker_supported = true, .params = &.{.{ .name = "session", .arg = .ssh_session }} },
    .ssh_exec = .{ .owner = .module, .module = "ssh", .name = "exec", .output = .ssh_exec, .failure = .ssh, .impure = true, .effects = ssh_io, .worker_supported = true, .params = &.{ .{ .name = "session", .arg = .ssh_session }, .{ .name = "command", .arg = .str }, .{ .name = "options", .arg = .record } } },
    .ssh_certainty = .{ .owner = .module, .module = "ssh", .name = "certainty", .output = .ssh_certainty, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "error", .arg = .ssh_error }} },
    .net_request = .{ .owner = .module, .module = "net", .name = "request", .output = .net_response, .effects = net, .worker_supported = cancellable_lookup, .params = &.{.{ .name = "request", .arg = .record }} },
    .net_download = .{ .owner = .module, .module = "net", .name = "download", .output = .net_transfer, .effects = net, .worker_supported = cancellable_lookup, .params = &.{.{ .name = "request", .arg = .record }} },
    .net_upload = .{ .owner = .module, .module = "net", .name = "upload", .output = .net_transfer, .effects = net, .params = &.{.{ .name = "request", .arg = .record }} },
    .test_mock = .{ .owner = .module, .module = "test", .name = "mock", .output = .unit, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "ctx", .arg = .test_context },
        .{ .name = "op", .arg = .str },
        .{ .name = "matcher", .arg = .record },
        .{ .name = "result", .arg = .any },
        .{ .name = "times", .arg = .int, .optional = true },
    } },
    .test_calls = .{ .owner = .module, .module = "test", .name = "calls", .output = .test_calls, .fallible = false, .effects = &.{}, .params = &.{
        .{ .name = "ctx", .arg = .test_context },
        .{ .name = "op", .arg = .str, .optional = true },
    } },
    .net_listen = .{ .owner = .module, .module = "net", .name = "listen", .output = .tcp_listener, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "host", .arg = .str },
        .{ .name = "port", .arg = .int },
    } },
    .net_connect = .{ .owner = .module, .module = "net", .name = "connect", .output = .tcp_connection, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "host", .arg = .str },
        .{ .name = "port", .arg = .int },
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
    } },
    .tcp_host = .{ .owner = .tcp_listener_method, .module = "TcpListener", .name = "host", .output = .str, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .tcp_local_host = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "local_host", .output = .str, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .tcp_local_port = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "local_port", .output = .int, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .tcp_peer_host = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "peer_host", .output = .str, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .tcp_peer_port = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "peer_port", .output = .int, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .udp_host = .{ .owner = .udp_socket_method, .module = "UdpSocket", .name = "host", .output = .str, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .udp_port = .{ .owner = .udp_socket_method, .module = "UdpSocket", .name = "port", .output = .int, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .net_udp_bind = .{ .owner = .module, .module = "net", .name = "udp_bind", .output = .udp_socket, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "host", .arg = .str },
        .{ .name = "port", .arg = .int },
        .{ .name = "interface", .arg = .str, .optional = true, .labeled = true },
        .{ .name = "broadcast", .arg = .bool, .optional = true, .labeled = true },
    } },
    .udp_send_to = .{ .owner = .udp_socket_method, .module = "UdpSocket", .name = "send_to", .output = .int, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
        .{ .name = "host", .arg = .str },
        .{ .name = "port", .arg = .int },
    } },
    .udp_recv_from = .{ .owner = .udp_socket_method, .module = "UdpSocket", .name = "recv_from", .output = .udp_received, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
    } },
    .udp_close = .{ .owner = .udp_socket_method, .module = "UdpSocket", .name = "close", .output = .unit, .effects = net, .failure = .network, .worker_supported = true, .params = &.{} },
    .tcp_port = .{ .owner = .tcp_listener_method, .module = "TcpListener", .name = "port", .output = .int, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .tcp_accept = .{ .owner = .tcp_listener_method, .module = "TcpListener", .name = "accept", .output = .tcp_connection, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
    } },
    .tcp_tls_accept = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "tls_accept", .output = .unit, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "cert_chain", .arg = .path, .labeled = true },
        .{ .name = "key", .arg = .path, .labeled = true },
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
        .{ .name = "version", .arg = .net_tls_version, .optional = true, .labeled = true },
        .{ .name = "alpn", .arg = .str_list, .optional = true, .labeled = true },
    } },
    .tcp_tls_connect = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "tls_connect", .output = .unit, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "server_name", .arg = .str },
        .{ .name = "ca_certificate", .arg = .path, .optional = true, .labeled = true },
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
        .{ .name = "alpn", .arg = .str_list, .optional = true, .labeled = true },
    } },
    .tcp_alpn = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "alpn", .output = .optional_str, .effects = net, .failure = .network, .worker_supported = true, .params = &.{} },
    .tcp_send_some = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "send_some", .output = .int, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
    } },
    .net_wait_ready = .{ .owner = .module, .module = "net", .name = "wait_ready", .output = .net_ready, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "readable", .arg = .tcp_connections },
        .{ .name = "writable", .arg = .tcp_connections, .optional = true, .labeled = true },
        .{ .name = "listeners", .arg = .tcp_listeners, .optional = true, .labeled = true },
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
    } },
    .net_parse_request_head = .{ .owner = .module, .module = "net", .name = "parse_request_head", .output = .net_request_head, .effects = &.{}, .failure = .network, .worker_supported = true, .params = &.{.{ .name = "bytes", .arg = .bytes }} },
    .net_open = .{ .owner = .module, .module = "net", .name = "open", .output = .http_stream, .effects = net, .failure = .network, .worker_supported = cancellable_lookup, .params = &.{.{ .name = "request", .arg = .record }} },
    .http_status = .{ .owner = .http_stream_method, .module = "HttpStream", .name = "status", .output = .int, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .http_reason = .{ .owner = .http_stream_method, .module = "HttpStream", .name = "reason", .output = .str, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .http_headers = .{ .owner = .http_stream_method, .module = "HttpStream", .name = "headers", .output = .net_headers, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .http_url = .{ .owner = .http_stream_method, .module = "HttpStream", .name = "url", .output = .str, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .http_effective_url = .{ .owner = .http_stream_method, .module = "HttpStream", .name = "effective_url", .output = .str, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .http_redirect_count = .{ .owner = .http_stream_method, .module = "HttpStream", .name = "redirect_count", .output = .int, .effects = &.{}, .fallible = false, .worker_supported = true, .params = &.{} },
    .http_read = .{ .owner = .http_stream_method, .module = "HttpStream", .name = "read", .output = .optional_bytes, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "max_bytes", .arg = .int },
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
    } },
    .http_close = .{ .owner = .http_stream_method, .module = "HttpStream", .name = "close", .output = .unit, .effects = net, .failure = .network, .worker_supported = true, .params = &.{} },
    .tcp_recv = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "recv", .output = .bytes, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "max_bytes", .arg = .int },
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
    } },
    .tcp_send = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "send", .output = .unit, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
        .{ .name = "timeout", .arg = .duration, .optional = true, .labeled = true },
    } },
    .tcp_shutdown = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "shutdown", .output = .unit, .effects = net, .failure = .network, .worker_supported = true, .params = &.{
        .{ .name = "how", .arg = .net_shutdown, .optional = true },
    } },
    .tcp_listener_close = .{ .owner = .tcp_listener_method, .module = "TcpListener", .name = "close", .output = .unit, .effects = net, .failure = .network, .worker_supported = true, .params = &.{} },
    .tcp_connection_close = .{ .owner = .tcp_connection_method, .module = "TcpConnection", .name = "close", .output = .unit, .effects = net, .failure = .network, .worker_supported = true, .params = &.{} },
    .net_start = .{ .owner = .module, .module = "net", .name = "start", .output = .net_job, .effects = net, .worker_supported = true, .params = &.{.{ .name = "request", .arg = .record }} },
    .net_job_wait = .{ .owner = .net_job_method, .module = "NetJob", .name = "wait", .output = .net_response, .effects = net, .worker_supported = true, .params = &.{} },
    .net_job_cancel = .{ .owner = .net_job_method, .module = "NetJob", .name = "cancel", .output = .unit, .effects = net, .worker_supported = true, .params = &.{} },
    .net_request_many = .{ .owner = .module, .module = "net", .name = "request_many", .output = .net_responses, .effects = net, .worker_supported = cancellable_lookup, .params = &.{.{ .name = "batch", .arg = .record }} },
    .net_download_many = .{ .owner = .module, .module = "net", .name = "download_many", .output = .net_transfers, .effects = net, .params = &.{.{ .name = "batch", .arg = .record }} },
    .net_pool = .{ .owner = .module, .module = "net", .name = "pool", .output = .net_pool, .effects = net, .params = &.{
        .{ .name = "name", .arg = .str, .optional = true },
        .{ .name = "max_idle_per_host", .arg = .int, .optional = true },
        .{ .name = "idle_timeout", .arg = .duration, .optional = true },
    } },
    .net_close_pool = .{ .owner = .module, .module = "net", .name = "close_pool", .output = .unit, .effects = net, .params = &.{.{ .name = "name", .arg = .str, .optional = true }} },
    .net_close_all_pools = .{ .owner = .module, .module = "net", .name = "close_all_pools", .output = .unit, .effects = net, .params = &.{} },
    .time_from_calendar = .{ .owner = .module, .module = "time", .name = "from_calendar", .output = .int, .effects = &.{.time}, .worker_supported = true, .params = &.{
        .{ .name = "year", .arg = .int },
        .{ .name = "month", .arg = .int },
        .{ .name = "day", .arg = .int },
        .{ .name = "hour", .arg = .int, .optional = true },
        .{ .name = "minute", .arg = .int, .optional = true },
        .{ .name = "second", .arg = .int, .optional = true },
        .{ .name = "utc", .arg = .bool, .optional = true },
        .{ .name = "normalize", .arg = .bool, .optional = true },
    } },
    .io_stdin_text = .{ .owner = .module, .module = "io", .name = "stdin_text", .output = .str, .effects = &.{.io}, .params = &.{} },
    .io_stdin_line = .{ .owner = .module, .module = "io", .name = "stdin_line", .output = .str, .effects = &.{.io}, .params = &.{} },
    .float_round = .{ .owner = .float_method, .module = "Float", .name = "round", .output = .int, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .float_format = .{ .owner = .float_method, .module = "Float", .name = "format", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "precision", .arg = .int, .optional = true },
    } },
    .str_repeat = .{ .owner = .str_method, .module = "Str", .name = "repeat", .output = .str, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "count", .arg = .int }} },
    .str_trim_end = .{ .owner = .str_method, .module = "Str", .name = "trim_end", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_nfc = .{ .owner = .str_method, .module = "Str", .name = "nfc", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_nfd = .{ .owner = .str_method, .module = "Str", .name = "nfd", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_nfkc = .{ .owner = .str_method, .module = "Str", .name = "nfkc", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_nfkd = .{ .owner = .str_method, .module = "Str", .name = "nfkd", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_remove_combining = .{ .owner = .str_method, .module = "Str", .name = "remove_combining", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_ord = .{ .owner = .str_method, .module = "Str", .name = "ord", .output = .optional_int, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_words = .{ .owner = .str_method, .module = "Str", .name = "words", .output = .str_list, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_close_matches = .{ .owner = .str_method, .module = "Str", .name = "close_matches", .output = .str_list, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "candidates", .arg = .str_list },
        .{ .name = "limit", .arg = .int, .optional = true },
        .{ .name = "cutoff", .arg = .float, .optional = true },
    } },
    .str_base64_decode = .{ .owner = .str_method, .module = "Str", .name = "base64_decode", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_base32_decode = .{ .owner = .str_method, .module = "Str", .name = "base32_decode", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .str_percent_decode = .{ .owner = .str_method, .module = "Str", .name = "percent_decode", .output = .str, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "plus_as_space", .arg = .bool, .optional = true },
    } },
    .bytes_pack_le = .{ .owner = .module, .module = "bytes", .name = "pack_le", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "value", .arg = .int },
        .{ .name = "width", .arg = .int },
    } },
    .bytes_pack_be = .{ .owner = .module, .module = "bytes", .name = "pack_be", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "value", .arg = .int },
        .{ .name = "width", .arg = .int },
    } },
    .bytes_unpack_le = .{ .owner = .module, .module = "bytes", .name = "unpack_le", .output = .int, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
        .{ .name = "width", .arg = .int },
        .{ .name = "offset", .arg = .uint, .optional = true },
    } },
    .bytes_pack_signed = .{ .owner = .module, .module = "bytes", .name = "pack_signed", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "value", .arg = .int },
        .{ .name = "width", .arg = .int },
        .{ .name = "endian", .arg = .str },
    } },
    .bytes_unpack_signed = .{ .owner = .module, .module = "bytes", .name = "unpack_signed", .output = .int, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
        .{ .name = "offset", .arg = .int },
        .{ .name = "width", .arg = .int },
        .{ .name = "endian", .arg = .str },
    } },
    .bytes_pack_float = .{ .owner = .module, .module = "bytes", .name = "pack_float", .output = .bytes, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "value", .arg = .float },
        .{ .name = "format", .arg = .str },
        .{ .name = "endian", .arg = .str },
    } },
    .bytes_repeat_prefix_count = .{ .owner = .module, .module = "bytes", .name = "repeat_prefix_count", .output = .int, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
        .{ .name = "pattern", .arg = .bytes },
    } },
    .bytes_human = .{ .owner = .module, .module = "bytes", .name = "human", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "size", .arg = .int },
    } },
    .bytes_zero_at = .{ .owner = .module, .module = "bytes", .name = "zero_at", .output = .int, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "offset", .arg = .uint },
        .{ .name = "length", .arg = .int },
        .{ .name = "create", .arg = .bool, .optional = true },
        .{ .name = "regular", .arg = .bool, .optional = true },
    } },
    .bytes_resize = .{ .owner = .module, .module = "bytes", .name = "resize", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "size", .arg = .int },
        .{ .name = "create", .arg = .bool, .optional = true },
        .{ .name = "exclusive", .arg = .bool, .optional = true },
        .{ .name = "regular", .arg = .bool, .optional = true },
    } },
    .bytes_copy = .{ .owner = .module, .module = "bytes", .name = "copy", .output = .bytes_copy, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "block_size", .arg = .int, .optional = true },
        .{ .name = "count", .arg = .int, .optional = true },
        .{ .name = "skip", .arg = .int, .optional = true },
        .{ .name = "seek", .arg = .int, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .bytes_copy_file = .{ .owner = .module, .module = "bytes", .name = "copy_file", .output = .bytes_copy, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "source", .arg = .path },
        .{ .name = "dest", .arg = .path },
        .{ .name = "source_offset", .arg = .int, .optional = true },
        .{ .name = "dest_offset", .arg = .int, .optional = true },
        .{ .name = "length", .arg = .int, .optional = true },
        .{ .name = "create", .arg = .bool, .optional = true },
        .{ .name = "truncate", .arg = .bool, .optional = true },
    } },
    .hash_md5 = .{ .owner = .module, .module = "hash", .name = "md5", .output = .digest, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
    } },
    .hash_sha1 = .{ .owner = .module, .module = "hash", .name = "sha1", .output = .digest, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
    } },
    .hash_sha256 = .{ .owner = .module, .module = "hash", .name = "sha256", .output = .digest, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
    } },
    .hash_sha512 = .{ .owner = .module, .module = "hash", .name = "sha512", .output = .digest, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
    } },
    .hash_md5_file = .{ .owner = .module, .module = "hash", .name = "md5", .output = .digest, .impure = true, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .hash_sha1_file = .{ .owner = .module, .module = "hash", .name = "sha1", .output = .digest, .impure = true, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .hash_sha256_file = .{ .owner = .module, .module = "hash", .name = "sha256", .output = .digest, .impure = true, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .hash_sha512_file = .{ .owner = .module, .module = "hash", .name = "sha512", .output = .digest, .impure = true, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
    } },
    .bytes_md5 = .{ .owner = .bytes_method, .module = "Bytes", .name = "md5", .output = .digest, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .bytes_sha1 = .{ .owner = .bytes_method, .module = "Bytes", .name = "sha1", .output = .digest, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .bytes_sha256 = .{ .owner = .bytes_method, .module = "Bytes", .name = "sha256", .output = .digest, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .bytes_sha512 = .{ .owner = .bytes_method, .module = "Bytes", .name = "sha512", .output = .digest, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .digest_hex = .{ .owner = .digest_method, .module = "Digest", .name = "hex", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .digest_base64 = .{ .owner = .digest_method, .module = "Digest", .name = "base64", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .hash_crc32 = .{ .owner = .module, .module = "hash", .name = "crc32", .output = .int, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
    } },
    .hash_crc32c = .{ .owner = .module, .module = "hash", .name = "crc32c", .output = .int, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "data", .arg = .bytes },
    } },
    .hash_digest_file = .{ .owner = .module, .module = "hash", .name = "digest_file", .output = .digest, .impure = true, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "algorithm", .arg = .str },
        .{ .name = "length", .arg = .int, .optional = true },
    } },
    .hash_digest_stdin = .{ .owner = .module, .module = "hash", .name = "digest_stdin", .output = .digest, .impure = true, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "algorithm", .arg = .str },
        .{ .name = "length", .arg = .int, .optional = true },
    } },
    .hash_digest_stream = .{ .owner = .module, .module = "hash", .name = "digest_stream", .output = .digest, .impure = true, .effects = &.{}, .params = &.{
        .{ .name = "chunks", .arg = .byte_stream },
        .{ .name = "algorithm", .arg = .str },
        .{ .name = "length", .arg = .int, .optional = true },
    } },
    .hash_checksum = .{ .owner = .module, .module = "hash", .name = "checksum", .output = .hash_checksum, .impure = true, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "algorithm", .arg = .str },
    } },
    .hash_checksum_stdin = .{ .owner = .module, .module = "hash", .name = "checksum_stdin", .output = .hash_checksum, .impure = true, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "algorithm", .arg = .str },
    } },
    .hash_parse_check_line = .{ .owner = .module, .module = "hash", .name = "parse_check_line", .output = .checksum_line, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "line", .arg = .str },
    } },
    .hash_verify_md5 = .{ .owner = .module, .module = "hash", .name = "verify_file", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "md5", .arg = .str, .labeled = true },
    } },
    .hash_verify_sha1 = .{ .owner = .module, .module = "hash", .name = "verify_file", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "sha1", .arg = .str, .labeled = true },
    } },
    .hash_verify_sha256 = .{ .owner = .module, .module = "hash", .name = "verify_file", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "sha256", .arg = .str, .labeled = true },
    } },
    .hash_verify_sha512 = .{ .owner = .module, .module = "hash", .name = "verify_file", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "sha512", .arg = .str, .labeled = true },
    } },
    .test_linux_fake = .{ .owner = .module, .module = "test", .name = "linux_fake", .output = .unit, .effects = &.{}, .params = &.{
        .{ .name = "ctx", .arg = .test_context },
        .{ .name = "settings", .arg = .record, .optional = true },
    } },
    .test_unix_fake = .{ .owner = .module, .module = "test", .name = "unix_fake", .output = .unit, .effects = &.{}, .params = &.{
        .{ .name = "ctx", .arg = .test_context },
        .{ .name = "settings", .arg = .record, .optional = true },
    } },
    .linux_root_device = .{ .owner = .module, .module = "linux", .name = "root_device", .output = .str, .effects = process, .params = &.{} },
    .linux_meminfo = .{ .owner = .module, .module = "linux", .name = "meminfo", .output = .linux_meminfo, .effects = process, .params = &.{} },
    .linux_modules = .{ .owner = .module, .module = "linux", .name = "modules", .output = .linux_modules, .effects = process, .params = &.{} },
    .linux_dmesg = .{ .owner = .module, .module = "linux", .name = "dmesg", .output = .linux_dmesg, .effects = process, .params = &.{} },
    .linux_is_mountpoint = .{ .owner = .module, .module = "linux", .name = "is_mountpoint", .output = .bool, .effects = process, .params = &.{.{ .name = "path", .arg = .path }} },
    .linux_disk_usage = .{ .owner = .module, .module = "linux", .name = "disk_usage", .output = .linux_disk_usage, .effects = process, .params = &.{.{ .name = "path", .arg = .path, .optional = true }} },
    .linux_sysctl_get = .{ .owner = .module, .module = "linux", .name = "sysctl_get", .output = .str, .effects = process, .params = &.{.{ .name = "key", .arg = .str }} },
    .linux_sysctl_set = .{ .owner = .module, .module = "linux", .name = "sysctl_set", .output = .unit, .effects = process, .params = &.{ .{ .name = "key", .arg = .str }, .{ .name = "value", .arg = .str } } },
    .linux_kill_all = .{ .owner = .module, .module = "linux", .name = "kill_all", .output = .unit, .effects = process, .params = &.{ .{ .name = "signal", .arg = .str, .optional = true }, .{ .name = "except_pid1", .arg = .bool, .optional = true } } },
    .linux_mknod = .{ .owner = .module, .module = "linux", .name = "mknod", .output = .unit, .effects = process, .params = &.{ .{ .name = "path", .arg = .path }, .{ .name = "kind", .arg = .str }, .{ .name = "major", .arg = .int }, .{ .name = "minor", .arg = .int } } },
    .linux_insmod = .{ .owner = .module, .module = "linux", .name = "insmod", .output = .unit, .effects = process, .params = &.{ .{ .name = "path", .arg = .path }, .{ .name = "params", .arg = .str, .optional = true } } },
    .linux_rmmod = .{ .owner = .module, .module = "linux", .name = "rmmod", .output = .unit, .effects = process, .params = &.{ .{ .name = "name", .arg = .str }, .{ .name = "force", .arg = .bool, .optional = true } } },
    .linux_pivot_root = .{ .owner = .module, .module = "linux", .name = "pivot_root", .output = .unit, .effects = process, .params = &.{ .{ .name = "new_root", .arg = .path }, .{ .name = "put_old", .arg = .path } } },
    .linux_switch_root = .{ .owner = .module, .module = "linux", .name = "switch_root", .output = .unit, .effects = process, .params = &.{ .{ .name = "new_root", .arg = .path }, .{ .name = "init", .arg = .path } } },
    .linux_hwclock = .{ .owner = .module, .module = "linux", .name = "hwclock", .output = .int, .effects = process, .params = &.{} },
    .linux_set_hwclock = .{ .owner = .module, .module = "linux", .name = "set_hwclock", .output = .unit, .effects = process, .params = &.{.{ .name = "epoch_ms", .arg = .int }} },
    .linux_set_system_clock = .{ .owner = .module, .module = "linux", .name = "set_system_clock", .output = .unit, .effects = process, .params = &.{.{ .name = "epoch_ms", .arg = .int }} },
    .linux_modinfo = .{ .owner = .module, .module = "linux", .name = "modinfo", .output = .linux_modinfo, .effects = process, .params = &.{.{ .name = "name", .arg = .process_word }} },
    .linux_module_plan = .{ .owner = .module, .module = "linux", .name = "module_plan", .output = .linux_module_plan, .effects = process, .params = &.{ .{ .name = "name", .arg = .str }, .{ .name = "params", .arg = .str, .optional = true }, .{ .name = "remove", .arg = .bool, .optional = true } } },
    .linux_modprobe = .{ .owner = .module, .module = "linux", .name = "modprobe", .output = .unit, .effects = process, .params = &.{ .{ .name = "name", .arg = .str }, .{ .name = "params", .arg = .str, .optional = true }, .{ .name = "remove", .arg = .bool, .optional = true } } },
    .linux_depmod = .{ .owner = .module, .module = "linux", .name = "depmod", .output = .unit, .effects = process, .params = &.{.{ .name = "version", .arg = .str, .optional = true }} },
    .linux_halt = .{ .owner = .module, .module = "linux", .name = "halt", .output = .unit, .effects = process, .params = &.{} },
    .linux_poweroff = .{ .owner = .module, .module = "linux", .name = "poweroff", .output = .unit, .effects = process, .params = &.{} },
    .linux_reboot = .{ .owner = .module, .module = "linux", .name = "reboot", .output = .unit, .effects = process, .params = &.{} },
    .json_declared_keys = .{ .owner = .module, .module = "json", .name = "declared_keys", .output = .str_list, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "text", .arg = .str },
        .{ .name = "path", .arg = .declared_path, .optional = true },
    } },
    .json_read = .{ .owner = .module, .module = "json", .name = "read", .output = .any, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "path", .arg = .path }} },
    .json_encode = .{ .owner = .module, .module = "json", .name = "encode", .output = .str, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "value", .arg = .json_value },
        .{ .name = "pretty", .arg = .bool, .optional = true },
        .{ .name = "ensure_ascii", .arg = .bool, .optional = true },
        .{ .name = "spaced", .arg = .bool, .optional = true },
        .{ .name = "field_order", .arg = .str_list, .optional = true },
    } },
    .json_write = .{ .owner = .module, .module = "json", .name = "write", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "value", .arg = .json_value },
        .{ .name = "pretty", .arg = .bool, .optional = true },
        .{ .name = "ensure_ascii", .arg = .bool, .optional = true },
        .{ .name = "spaced", .arg = .bool, .optional = true },
        .{ .name = "field_order", .arg = .str_list, .optional = true },
    } },
    .shlex_quote = .{ .owner = .module, .module = "shlex", .name = "quote", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "value", .arg = .str }} },
    .shlex_split = .{ .owner = .module, .module = "shlex", .name = "split", .output = .str_list, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .shlex_join = .{ .owner = .module, .module = "shlex", .name = "join", .output = .str, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "argv", .arg = .str_list }} },
    .elf_inspect = .{ .owner = .module, .module = "elf", .name = "inspect", .output = .elf_info, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "path", .arg = .path }} },
    .diff_unified = .{ .owner = .module, .module = "diff", .name = "unified", .output = .diff_result, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "original", .arg = .path },
        .{ .name = "modified", .arg = .path },
        .{ .name = "context", .arg = .int, .optional = true },
    } },
    .patch_apply = .{ .owner = .module, .module = "patch", .name = "apply", .output = .patch_result, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "root", .arg = .path },
        .{ .name = "text", .arg = .str },
        .{ .name = "strip_components", .arg = .int, .optional = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .mime_lookup_ext = .{ .owner = .module, .module = "mime", .name = "lookup_ext", .output = .mime_info, .fallible = false, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "ext", .arg = .str }} },
    .mime_lookup_path = .{ .owner = .module, .module = "mime", .name = "lookup_path", .output = .mime_info, .fallible = false, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "path", .arg = .path }} },
    .mime_parse = .{ .owner = .module, .module = "mime", .name = "parse", .output = .mime_parse, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "value", .arg = .str }} },
    .json_encode_lines = .{ .owner = .module, .module = "json", .name = "encode_lines", .output = .str, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "values", .arg = .any_list }} },
    .json_write_lines = .{ .owner = .module, .module = "json", .name = "write_lines", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "values", .arg = .json_list },
        .{ .name = "ensure_ascii", .arg = .bool, .optional = true },
        .{ .name = "field_order", .arg = .str_list, .optional = true },
    } },
    .toml_declared_keys = .{ .owner = .module, .module = "toml", .name = "declared_keys", .output = .str_list, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "text", .arg = .str }, .{ .name = "path", .arg = .str_list, .optional = true } } },
    .toml_decode = .{ .owner = .module, .module = "toml", .name = "decode", .output = .any, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .toml_encode = .{ .owner = .module, .module = "toml", .name = "encode", .output = .str, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "value", .arg = .any },
        .{ .name = "source", .arg = .optional_str, .optional = true, .labeled = true },
    } },
    .toml_read = .{ .owner = .module, .module = "toml", .name = "read", .output = .any, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "path", .arg = .path }} },
    .toml_write = .{ .owner = .module, .module = "toml", .name = "write", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{ .{ .name = "path", .arg = .path }, .{ .name = "value", .arg = .any }, .{ .name = "overwrite", .arg = .bool, .optional = true, .labeled = true } } },
    .yaml_compose = .{ .owner = .module, .module = "yaml", .name = "compose", .output = .yaml_documents, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .yaml_source = .{ .owner = .module, .module = "yaml", .name = "source", .output = .yaml_source_documents, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .yaml_decode = .{ .owner = .module, .module = "yaml", .name = "decode", .output = .any, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .yaml_encode = .{ .owner = .module, .module = "yaml", .name = "encode", .output = .str, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "value", .arg = .any }} },
    .yaml_read = .{ .owner = .module, .module = "yaml", .name = "read", .output = .any, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "path", .arg = .path }} },
    .yaml_write = .{ .owner = .module, .module = "yaml", .name = "write", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{ .{ .name = "path", .arg = .path }, .{ .name = "value", .arg = .any }, .{ .name = "overwrite", .arg = .bool, .optional = true, .labeled = true } } },
    .ini_decode = .{ .owner = .module, .module = "ini", .name = "decode", .output = .record, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "text", .arg = .str }} },
    .ini_encode = .{ .owner = .module, .module = "ini", .name = "encode", .output = .str, .effects = &.{}, .worker_supported = true, .params = &.{.{ .name = "value", .arg = .record }} },
    .ini_read = .{ .owner = .module, .module = "ini", .name = "read", .output = .record, .effects = fs, .worker_supported = true, .params = &.{.{ .name = "path", .arg = .path }} },
    .ini_write = .{ .owner = .module, .module = "ini", .name = "write", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "value", .arg = .record },
        .{ .name = "overwrite", .arg = .bool, .optional = true },
    } },
    .csv_decode = .{ .owner = .module, .module = "csv", .name = "decode", .output = .any, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "text", .arg = .str },
        .{ .name = "headers", .arg = .bool, .optional = true, .labeled = true },
        .{ .name = "delimiter", .arg = .str, .optional = true, .labeled = true },
    } },
    .csv_encode = .{ .owner = .module, .module = "csv", .name = "encode", .output = .str, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "value", .arg = .any },
        .{ .name = "headers", .arg = .bool, .optional = true, .labeled = true },
        .{ .name = "delimiter", .arg = .str, .optional = true, .labeled = true },
        .{ .name = "columns", .arg = .str_list, .optional = true, .labeled = true },
        .{ .name = "escape_formulas", .arg = .bool, .optional = true, .labeled = true },
    } },
    .csv_read = .{ .owner = .module, .module = "csv", .name = "read", .output = .any, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "headers", .arg = .bool, .optional = true, .labeled = true },
        .{ .name = "delimiter", .arg = .str, .optional = true, .labeled = true },
    } },
    .csv_write = .{ .owner = .module, .module = "csv", .name = "write", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "path", .arg = .path },
        .{ .name = "value", .arg = .any },
        .{ .name = "headers", .arg = .bool, .optional = true, .labeled = true },
        .{ .name = "delimiter", .arg = .str, .optional = true, .labeled = true },
        .{ .name = "columns", .arg = .str_list, .optional = true, .labeled = true },
        .{ .name = "escape_formulas", .arg = .bool, .optional = true, .labeled = true },
        .{ .name = "overwrite", .arg = .bool, .optional = true, .labeled = true },
    } },
    .codec_decode = .{ .owner = .module, .module = "codec", .name = "decode", .output = .any, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "text", .arg = .str } } },
    .codec_decode_as = .{ .owner = .module, .module = "codec", .name = "decode_as", .output = .any, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "text", .arg = .str } } },
    .codec_read_as = .{ .owner = .module, .module = "codec", .name = "read_as", .output = .any, .failure = .codec, .effects = fs, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "path", .arg = .path } } },
    .codec_decode_bytes = .{ .owner = .module, .module = "codec", .name = "decode_bytes", .output = .any, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "bytes", .arg = .bytes } } },
    .codec_encode = .{ .owner = .module, .module = "codec", .name = "encode", .output = .str, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{
        .{ .name = "format", .arg = .str },
        .{ .name = "value", .arg = .any },
        .{ .name = "source", .arg = .optional_str, .optional = true, .labeled = true },
    } },
    .codec_encode_bytes = .{ .owner = .module, .module = "codec", .name = "encode_bytes", .output = .bytes, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "value", .arg = .any } } },
    .codec_encode_all = .{ .owner = .module, .module = "codec", .name = "encode_all", .output = .str, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "values", .arg = .any_list } } },
    .codec_encode_all_bytes = .{ .owner = .module, .module = "codec", .name = "encode_all_bytes", .output = .bytes, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "values", .arg = .any_list } } },
    .codec_read = .{ .owner = .module, .module = "codec", .name = "read", .output = .any, .effects = fs, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "path", .arg = .path } } },
    .codec_write = .{ .owner = .module, .module = "codec", .name = "write", .output = .unit, .effects = fs, .worker_supported = true, .params = &.{
        .{ .name = "format", .arg = .str },
        .{ .name = "path", .arg = .path },
        .{ .name = "value", .arg = .any },
        .{ .name = "overwrite", .arg = .bool, .optional = true, .labeled = true },
    } },
    .codec_decode_all = .{ .owner = .module, .module = "codec", .name = "decode_all", .output = .codec_sequence, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "text", .arg = .str } } },
    .codec_decode_all_bytes = .{ .owner = .module, .module = "codec", .name = "decode_all_bytes", .output = .codec_sequence, .failure = .codec, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "bytes", .arg = .bytes } } },
    .codec_read_all = .{ .owner = .module, .module = "codec", .name = "read_all", .output = .codec_sequence, .effects = fs, .params = &.{ .{ .name = "format", .arg = .str }, .{ .name = "path", .arg = .path } } },
    .codec_formats = .{ .owner = .module, .module = "codec", .name = "formats", .output = .codec_formats, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{} },
    .syntax_inspect = .{ .owner = .module, .module = "syntax", .name = "inspect", .output = .syntax_snapshot, .fallible = false, .effects = &.{}, .worker_supported = true, .params = &.{ .{ .name = "source", .arg = .str }, .{ .name = "include_groups", .arg = .bool } } },
};

const signatures = blk: {
    @setEvalBranchQuota(20_000);
    var result: std.EnumArray(Call, Signature) = .initUndefined();
    for (std.enums.values(Call)) |call| {
        result.set(call, @field(signature_values, @tagName(call)));
    }
    break :blk result;
};

/// The path overload of a `hash` digest function, which shares its name
/// with the in-memory one.
pub fn fileDigest(name: []const u8) ?Call {
    const calls = [_]Call{ .hash_md5_file, .hash_sha1_file, .hash_sha256_file, .hash_sha512_file };
    for (calls) |call| if (std.mem.eql(u8, call.signature().name, name)) return call;
    return null;
}

/// `hash.verify_file` takes its algorithm from the checksum argument's label.
pub fn verifyFile(label: []const u8) ?Call {
    const calls = [_]Call{ .hash_verify_md5, .hash_verify_sha1, .hash_verify_sha256, .hash_verify_sha512 };
    for (calls) |call| if (std.mem.eql(u8, call.signature().params[1].name, label)) return call;
    return null;
}

pub fn find(owner: Owner, module: []const u8, name: []const u8) ?Call {
    for (std.enums.values(Call)) |call| {
        const entry = signatures.getPtrConst(call);
        if (entry.owner == owner and std.mem.eql(u8, entry.name, name) and std.mem.eql(u8, entry.module, module)) return call;
    }
    return null;
}

/// The operands a lowered call carries: the receiver of a method, then one per
/// parameter, `ir.none` for an omitted optional one.
pub fn operandCount(call: Call) usize {
    const entry = call.signature();
    return entry.params.len + @intFromBool(entry.owner.receiver() != null);
}

pub fn operandArg(call: Call, index: usize) Arg {
    const entry = call.signature();
    if (entry.owner.receiver()) |receiver| return if (index == 0) receiver else entry.params[index - 1].arg;
    return entry.params[index].arg;
}

pub fn operandOptional(call: Call, index: usize) bool {
    const entry = call.signature();
    if (entry.owner.receiver() != null) return index != 0 and entry.params[index - 1].optional;
    return entry.params[index].optional;
}

const Wrap = enum { plain, optional, list };

/// `shape`, when set, is a record item's fields and replaces `item`.
const ShapeField = struct { name: []const u8, item: types.Type = .poison, wrap: Wrap = .plain, shape: ?[]const ShapeField = null };

/// `time.to_calendar`'s record, with its fields in record order.
pub const bytes_comparison_fields = [_]ShapeField{
    .{ .name = "byte", .item = .int },
    .{ .name = "equal", .item = .bool },
    .{ .name = "left", .item = .int },
    .{ .name = "line", .item = .int },
    .{ .name = "right", .item = .int },
};

const bytes_copy_fields = [_]ShapeField{
    .{ .name = "blocks", .item = .int },
    .{ .name = "bytes", .item = .int },
};

const hash_checksum_fields = [_]ShapeField{
    .{ .name = "checksum", .item = .int },
    .{ .name = "size", .item = .int },
};

const checksum_line_fields = [_]ShapeField{
    .{ .name = "binary", .item = .bool },
    .{ .name = "hex", .item = .str },
    .{ .name = "path", .item = .str },
};

pub const calendar_fields = [_]ShapeField{
    .{ .name = "day", .item = .int },
    .{ .name = "hour", .item = .int },
    .{ .name = "minute", .item = .int },
    .{ .name = "month", .item = .int },
    .{ .name = "nanosecond", .item = .int },
    .{ .name = "offset_seconds", .item = .int },
    .{ .name = "second", .item = .int },
    .{ .name = "weekday", .item = .int },
    .{ .name = "year", .item = .int },
};

/// `UserRecord`, with its fields in record order.
pub const user_record_fields = [_]ShapeField{
    .{ .name = "gid", .item = .int },
    .{ .name = "home", .item = .path },
    .{ .name = "name", .item = .str },
    .{ .name = "shell", .item = .str },
    .{ .name = "uid", .item = .int },
};

/// `GroupRecord`, with its fields in record order.
pub const group_record_fields = [_]ShapeField{
    .{ .name = "gid", .item = .int },
    .{ .name = "members", .item = .str, .wrap = .list },
    .{ .name = "name", .item = .str },
};

/// `UnixGroupId`, with its fields in record order.
pub const unix_group_id_fields = [_]ShapeField{
    .{ .name = "gid", .item = .int },
    .{ .name = "name", .item = .str },
};

/// `UnixId`, with its fields in record order.
pub const unix_id_fields = [_]ShapeField{
    .{ .name = "egid", .item = .int },
    .{ .name = "euid", .item = .int },
    .{ .name = "gid", .item = .int },
    .{ .name = "groups", .shape = &unix_group_id_fields, .wrap = .list },
    .{ .name = "supplementary", .item = .int, .wrap = .list },
    .{ .name = "uid", .item = .int },
};

/// `LinuxFileAttrs`, with its fields in record order.
const linux_file_attrs_fields = [_]ShapeField{
    .{ .name = "append_only", .item = .bool },
    .{ .name = "compression_requested", .item = .bool },
    .{ .name = "dirsync", .item = .bool },
    .{ .name = "flags", .item = .int },
    .{ .name = "immutable", .item = .bool },
    .{ .name = "indexed_directory", .item = .bool },
    .{ .name = "journaled_data", .item = .bool },
    .{ .name = "no_atime", .item = .bool },
    .{ .name = "no_dump", .item = .bool },
    .{ .name = "no_tailmerging", .item = .bool },
    .{ .name = "secure_deletion", .item = .bool },
    .{ .name = "sync", .item = .bool },
    .{ .name = "top_of_directory_hierarchies", .item = .bool },
    .{ .name = "undelete", .item = .bool },
};

/// `LinuxPartition`, with its fields in record order.
const linux_partition_fields = [_]ShapeField{
    .{ .name = "end", .item = .int },
    .{ .name = "index", .item = .int },
    .{ .name = "name", .item = .str },
    .{ .name = "size", .item = .int },
    .{ .name = "start", .item = .int },
    .{ .name = "type", .item = .str },
    .{ .name = "uuid", .item = .str },
};

/// `LinuxPartitionTable`, with its fields in record order.
const linux_partition_table_fields = [_]ShapeField{
    .{ .name = "id", .item = .str },
    .{ .name = "label", .item = .str },
    .{ .name = "partitions", .shape = &linux_partition_fields, .wrap = .list },
    .{ .name = "sector_size", .item = .int },
};

/// `LinuxModule`, with its fields in record order.
const linux_module_fields = [_]ShapeField{
    .{ .name = "name", .item = .str },
    .{ .name = "ref_count", .item = .int },
    .{ .name = "size", .item = .int },
    .{ .name = "used_by", .item = .str, .wrap = .list },
};

/// `LinuxDiskUsage`, with its fields in record order.
const linux_disk_usage_fields = [_]ShapeField{
    .{ .name = "available", .item = .int },
    .{ .name = "device", .item = .str },
    .{ .name = "fstype", .item = .str },
    .{ .name = "mount", .item = .str },
    .{ .name = "total", .item = .int },
    .{ .name = "used", .item = .int },
};

/// A module parameter inside `LinuxModinfo`, with its fields in record order.
const linux_module_param_fields = [_]ShapeField{
    .{ .name = "description", .item = .str },
    .{ .name = "name", .item = .str },
    .{ .name = "type", .item = .str },
};

/// `LinuxModinfo`, with its fields in record order.
const linux_modinfo_fields = [_]ShapeField{
    .{ .name = "description", .item = .str },
    .{ .name = "fields", .shape = &env_text_entry_fields, .wrap = .list },
    .{ .name = "filename", .item = .path },
    .{ .name = "license", .item = .str },
    .{ .name = "name", .item = .str },
    .{ .name = "params", .shape = &linux_module_param_fields, .wrap = .list },
    .{ .name = "version", .item = .str },
};

/// `LinuxModulePlan`, with its fields in record order.
const linux_module_plan_fields = [_]ShapeField{
    .{ .name = "filename", .item = .path },
    .{ .name = "loaded", .item = .bool },
    .{ .name = "name", .item = .str },
    .{ .name = "params", .item = .str },
};

/// `LinuxSystemVSemaphoreElement`, with its fields in record order.
const linux_semaphore_element_fields = [_]ShapeField{
    .{ .name = "pid", .item = .int },
    .{ .name = "value", .item = .int },
    .{ .name = "waiting_for_increase", .item = .int },
    .{ .name = "waiting_for_zero", .item = .int },
};

/// `LinuxCpuSample`, with its fields in record order.
const linux_cpu_sample_fields = [_]ShapeField{
    .{ .name = "idle", .item = .int },
    .{ .name = "iowait", .item = .int },
    .{ .name = "irq", .item = .int },
    .{ .name = "nice", .item = .int },
    .{ .name = "softirq", .item = .int },
    .{ .name = "steal", .item = .int },
    .{ .name = "system", .item = .int },
    .{ .name = "user", .item = .int },
};

/// `LinuxDiskSample`, with its fields in record order.
const linux_disk_sample_fields = [_]ShapeField{
    .{ .name = "in_flight", .item = .int },
    .{ .name = "io_ms", .item = .int },
    .{ .name = "major", .item = .int },
    .{ .name = "minor", .item = .int },
    .{ .name = "name", .item = .str },
    .{ .name = "read_ms", .item = .int },
    .{ .name = "reads_completed", .item = .int },
    .{ .name = "reads_merged", .item = .int },
    .{ .name = "sectors_read", .item = .int },
    .{ .name = "sectors_written", .item = .int },
    .{ .name = "weighted_io_ms", .item = .int },
    .{ .name = "write_ms", .item = .int },
    .{ .name = "writes_completed", .item = .int },
    .{ .name = "writes_merged", .item = .int },
};

/// The memory record inside `LinuxSample`, with its fields in record order.
const linux_memory_sample_fields = [_]ShapeField{
    .{ .name = "available", .item = .int },
    .{ .name = "buffers", .item = .int },
    .{ .name = "cached", .item = .int },
    .{ .name = "free", .item = .int },
    .{ .name = "shared", .item = .int },
    .{ .name = "sreclaimable", .item = .int },
    .{ .name = "swap_free", .item = .int },
    .{ .name = "swap_total", .item = .int },
    .{ .name = "total", .item = .int },
};

/// `LinuxProcessSample`, with its fields in record order.
const linux_process_sample_fields = [_]ShapeField{
    .{ .name = "argv", .item = .str },
    .{ .name = "argv0", .item = .str },
    .{ .name = "command", .item = .str },
    .{ .name = "cpu_ticks", .item = .int },
    .{ .name = "nice", .item = .int },
    .{ .name = "parent_pid", .item = .int },
    .{ .name = "pgrp", .item = .int },
    .{ .name = "pid", .item = .int },
    .{ .name = "priority", .item = .int },
    .{ .name = "processor", .item = .int },
    .{ .name = "rss_bytes", .item = .int },
    .{ .name = "runtime_seconds", .item = .int },
    .{ .name = "session", .item = .int },
    .{ .name = "start_ticks", .item = .int },
    .{ .name = "start_time", .item = .str },
    .{ .name = "start_time_ms", .item = .int },
    .{ .name = "status", .item = .str },
    .{ .name = "system_ticks", .item = .int },
    .{ .name = "thread_count", .item = .int },
    .{ .name = "ticks_per_second", .item = .int },
    .{ .name = "tty", .item = .str },
    .{ .name = "tty_number", .item = .int },
    .{ .name = "uid", .item = .int },
    .{ .name = "user", .item = .str },
    .{ .name = "user_ticks", .item = .int },
    .{ .name = "vsize_bytes", .item = .int },
};

/// `LinuxSample`, with its fields in record order.
const linux_sample_fields = [_]ShapeField{
    .{ .name = "blocked", .item = .int },
    .{ .name = "context_switches", .item = .int },
    .{ .name = "cpu", .shape = &linux_cpu_sample_fields },
    .{ .name = "disks", .shape = &linux_disk_sample_fields, .wrap = .list },
    .{ .name = "interrupts", .item = .int },
    .{ .name = "memory", .shape = &linux_memory_sample_fields },
    .{ .name = "page_in_kib", .item = .int },
    .{ .name = "page_out_kib", .item = .int },
    .{ .name = "page_size", .item = .int },
    .{ .name = "processes", .shape = &linux_process_sample_fields, .wrap = .list },
    .{ .name = "processes_created", .item = .int },
    .{ .name = "running", .item = .int },
    .{ .name = "sampled_at_ms", .item = .int },
    .{ .name = "swap_in_pages", .item = .int },
    .{ .name = "swap_out_pages", .item = .int },
    .{ .name = "ticks_per_second", .item = .int },
    .{ .name = "uptime_ms", .item = .int },
};

const linux_control_message_fields = [_]ShapeField{
    .{ .name = "data", .item = .bytes },
    .{ .name = "level", .item = .int },
    .{ .name = "type", .item = .int },
};

const udp_received_fields = [_]ShapeField{
    .{ .name = "data", .item = .bytes },
    .{ .name = "host", .item = .str },
    .{ .name = "port", .item = .int },
};

const net_header_fields = [_]ShapeField{
    .{ .name = "name", .item = .str },
    .{ .name = "value", .item = .str },
};

const net_ready_fields = [_]ShapeField{
    .{ .name = "http2", .item = .int, .wrap = .list },
    .{ .name = "listeners", .item = .int, .wrap = .list },
    .{ .name = "readable", .item = .int, .wrap = .list },
    .{ .name = "writable", .item = .int, .wrap = .list },
};

const net_request_head_fields = [_]ShapeField{
    .{ .name = "consumed", .item = .int },
    .{ .name = "headers", .shape = &net_header_fields, .wrap = .list },
    .{ .name = "method", .item = .str },
    .{ .name = "target", .item = .str },
    .{ .name = "version", .item = .str },
};

const linux_received_message_fields = [_]ShapeField{
    .{ .name = "address", .shape = &linux_socket_address_fields },
    .{ .name = "control", .shape = &linux_control_message_fields, .wrap = .list },
    .{ .name = "data", .item = .bytes },
    .{ .name = "flags", .item = .int },
    .{ .name = "rights_closed", .item = .int },
    .{ .name = "size", .item = .int },
};

const linux_netlink_message_fields = [_]ShapeField{
    .{ .name = "flags", .item = .int },
    .{ .name = "payload", .item = .bytes },
    .{ .name = "pid", .item = .int },
    .{ .name = "seq", .item = .int },
    .{ .name = "type", .item = .int },
};

const linux_netlink_ack_fields = [_]ShapeField{
    .{ .name = "errno", .item = .int },
    .{ .name = "port_id", .item = .int },
    .{ .name = "request_type", .item = .int },
    .{ .name = "sequence", .item = .int },
};

const linux_netlink_attribute_fields = [_]ShapeField{
    .{ .name = "data", .item = .bytes },
    .{ .name = "kind", .item = .int },
};

const linux_network_link_fields = [_]ShapeField{
    .{ .name = "address", .item = .bytes, .wrap = .optional },
    .{ .name = "attributes", .shape = &linux_netlink_attribute_fields, .wrap = .list },
    .{ .name = "broadcast", .item = .bytes, .wrap = .optional },
    .{ .name = "flags", .item = .int },
    .{ .name = "hardware_type", .item = .int },
    .{ .name = "ifindex", .item = .int },
    .{ .name = "kind", .item = .str, .wrap = .optional },
    .{ .name = "lower_ifindex", .item = .int, .wrap = .optional },
    .{ .name = "master_ifindex", .item = .int, .wrap = .optional },
    .{ .name = "mtu", .item = .int, .wrap = .optional },
    .{ .name = "name", .item = .str, .wrap = .optional },
    .{ .name = "name_bytes", .item = .bytes, .wrap = .optional },
    .{ .name = "operstate", .item = .int, .wrap = .optional },
    .{ .name = "rx_bytes", .item = .int, .wrap = .optional },
    .{ .name = "tx_bytes", .item = .int, .wrap = .optional },
};

const linux_network_address_fields = [_]ShapeField{
    .{ .name = "address", .item = .str, .wrap = .optional },
    .{ .name = "attributes", .shape = &linux_netlink_attribute_fields, .wrap = .list },
    .{ .name = "broadcast", .item = .str, .wrap = .optional },
    .{ .name = "family", .item = .str },
    .{ .name = "flags", .item = .int },
    .{ .name = "ifindex", .item = .int },
    .{ .name = "label", .item = .str, .wrap = .optional },
    .{ .name = "local", .item = .str, .wrap = .optional },
    .{ .name = "preferred_lifetime_seconds", .item = .int, .wrap = .optional },
    .{ .name = "prefix_length", .item = .int },
    .{ .name = "scope", .item = .int },
    .{ .name = "valid_lifetime_seconds", .item = .int, .wrap = .optional },
};

const linux_network_nexthop_fields = [_]ShapeField{
    .{ .name = "flags", .item = .int },
    .{ .name = "gateway", .item = .str, .wrap = .optional },
    .{ .name = "hops", .item = .int },
    .{ .name = "ifindex", .item = .int },
};

const linux_network_route_fields = [_]ShapeField{
    .{ .name = "attributes", .shape = &linux_netlink_attribute_fields, .wrap = .list },
    .{ .name = "destination", .item = .str, .wrap = .optional },
    .{ .name = "destination_prefix_length", .item = .int },
    .{ .name = "family", .item = .str },
    .{ .name = "flags", .item = .int },
    .{ .name = "gateway", .item = .str, .wrap = .optional },
    .{ .name = "input_ifindex", .item = .int, .wrap = .optional },
    .{ .name = "nexthops", .shape = &linux_network_nexthop_fields, .wrap = .list },
    .{ .name = "output_ifindex", .item = .int, .wrap = .optional },
    .{ .name = "preferred_source", .item = .str, .wrap = .optional },
    .{ .name = "priority", .item = .int, .wrap = .optional },
    .{ .name = "protocol", .item = .int },
    .{ .name = "route_type", .item = .int },
    .{ .name = "scope", .item = .int },
    .{ .name = "source", .item = .str, .wrap = .optional },
    .{ .name = "source_prefix_length", .item = .int },
    .{ .name = "table", .item = .int },
    .{ .name = "tos", .item = .int },
};

const linux_network_rule_fields = [_]ShapeField{
    .{ .name = "action", .item = .int },
    .{ .name = "attributes", .shape = &linux_netlink_attribute_fields, .wrap = .list },
    .{ .name = "destination", .item = .str, .wrap = .optional },
    .{ .name = "destination_prefix_length", .item = .int },
    .{ .name = "family", .item = .str },
    .{ .name = "flags", .item = .int },
    .{ .name = "fwmark", .item = .int, .wrap = .optional },
    .{ .name = "fwmask", .item = .int, .wrap = .optional },
    .{ .name = "input_name", .item = .str, .wrap = .optional },
    .{ .name = "output_name", .item = .str, .wrap = .optional },
    .{ .name = "priority", .item = .int, .wrap = .optional },
    .{ .name = "source", .item = .str, .wrap = .optional },
    .{ .name = "source_prefix_length", .item = .int },
    .{ .name = "table", .item = .int },
};

const linux_network_issue_fields = [_]ShapeField{
    .{ .name = "errno", .item = .int, .wrap = .optional },
    .{ .name = "error_kind", .item = .str },
    .{ .name = "message", .item = .str },
    .{ .name = "object", .item = .str },
    .{ .name = "state", .item = .str },
};

const linux_network_dump_fields = [_]ShapeField{
    .{ .name = "addresses", .shape = &linux_network_address_fields, .wrap = .list },
    .{ .name = "enumeration_succeeded", .item = .bool },
    .{ .name = "issues", .shape = &linux_network_issue_fields, .wrap = .list },
    .{ .name = "links", .shape = &linux_network_link_fields, .wrap = .list },
    .{ .name = "routes", .shape = &linux_network_route_fields, .wrap = .list },
    .{ .name = "rules", .shape = &linux_network_rule_fields, .wrap = .list },
    .{ .name = "state", .item = .str },
};

const linux_sg_io_fields = [_]ShapeField{
    .{ .name = "data", .item = .bytes },
    .{ .name = "driver_status", .item = .uint },
    .{ .name = "host_status", .item = .uint },
    .{ .name = "resid", .item = .uint },
    .{ .name = "sense", .item = .bytes },
    .{ .name = "status", .item = .uint },
};

const linux_ata_result_fields = [_]ShapeField{
    .{ .name = "data", .item = .bytes },
    .{ .name = "device", .item = .uint },
    .{ .name = "error", .item = .uint },
    .{ .name = "lba_high", .item = .uint },
    .{ .name = "lba_low", .item = .uint },
    .{ .name = "lba_mid", .item = .uint },
    .{ .name = "sector_count", .item = .uint },
    .{ .name = "sense", .item = .bytes },
    .{ .name = "status", .item = .uint },
};

const linux_ata_smart_status_fields = [_]ShapeField{
    .{ .name = "error", .item = .uint },
    .{ .name = "lba_high", .item = .uint },
    .{ .name = "lba_mid", .item = .uint },
    .{ .name = "passed", .item = .bool },
    .{ .name = "status", .item = .uint },
};

const linux_nvme_command_fields = [_]ShapeField{
    .{ .name = "data", .item = .bytes },
    .{ .name = "result", .item = .uint },
    .{ .name = "status", .item = .uint },
};

const linux_block_signatures_fields = [_]ShapeField{
    .{ .name = "kind", .item = .str },
    .{ .name = "magic", .item = .bytes },
    .{ .name = "offset", .item = .uint },
    .{ .name = "type", .item = .str },
};

const linux_blockdev_info_fields = [_]ShapeField{
    .{ .name = "logical_sector_bytes", .item = .uint },
    .{ .name = "physical_sector_bytes", .item = .uint },
    .{ .name = "read_only", .item = .bool },
    .{ .name = "size_bytes", .item = .uint },
};

const linux_uevent_env_fields = [_]ShapeField{
    .{ .name = "name", .item = .str },
    .{ .name = "value", .item = .str },
};

const linux_uevent_stream_fields = [_]ShapeField{
    .{ .name = "action", .item = .str },
    .{ .name = "devname", .item = .str },
    .{ .name = "devpath", .item = .str },
    .{ .name = "env", .shape = &linux_uevent_env_fields, .wrap = .list },
    .{ .name = "subsystem", .item = .str },
};

const linux_block_devices_fields = [_]ShapeField{
    .{ .name = "name", .item = .str },
    .{ .name = "partitioned", .item = .bool },
    .{ .name = "partitions", .item = .path, .wrap = .list },
    .{ .name = "path", .item = .path },
    .{ .name = "removable", .item = .bool },
    .{ .name = "rotational", .item = .bool },
    .{ .name = "sector_size", .item = .int },
    .{ .name = "sectors", .item = .int },
    .{ .name = "size", .item = .int },
};

const linux_rfkill_list_fields = [_]ShapeField{
    .{ .name = "hard_blocked", .item = .bool },
    .{ .name = "id", .item = .int },
    .{ .name = "name", .item = .str },
    .{ .name = "soft_blocked", .item = .bool },
    .{ .name = "type", .item = .str },
};

const linux_loop_list_fields = [_]ShapeField{
    .{ .name = "device", .item = .path },
    .{ .name = "file", .item = .path },
    .{ .name = "offset", .item = .int },
    .{ .name = "size", .item = .int },
};

const linux_blkid_fields = [_]ShapeField{
    .{ .name = "label", .item = .str },
    .{ .name = "part_entry_uuid", .item = .str },
    .{ .name = "part_table_type", .item = .str },
    .{ .name = "type", .item = .str },
    .{ .name = "uuid", .item = .str },
};

const linux_fsck_fields = [_]ShapeField{
    .{ .name = "errors", .item = .str, .wrap = .list },
    .{ .name = "status", .item = .int },
};

const linux_storage_candidate_fields = [_]ShapeField{
    .{ .name = "controller", .item = .path, .wrap = .optional },
    .{ .name = "firmware", .item = .str, .wrap = .optional },
    .{ .name = "kind", .item = .str },
    .{ .name = "model", .item = .str, .wrap = .optional },
    .{ .name = "name", .item = .str },
    .{ .name = "path", .item = .path },
    .{ .name = "protocol", .item = .str },
    .{ .name = "removable", .item = .bool, .wrap = .optional },
    .{ .name = "rotational", .item = .bool, .wrap = .optional },
    .{ .name = "serial", .item = .str, .wrap = .optional },
    .{ .name = "size_bytes", .item = .uint, .wrap = .optional },
};

const linux_namespace_fields = [_]ShapeField{
    .{ .name = "command", .item = .str },
    .{ .name = "netnsid", .item = .int, .wrap = .optional },
    .{ .name = "nprocs", .item = .int },
    .{ .name = "ns", .item = .int },
    .{ .name = "nsfs", .item = .path, .wrap = .list },
    .{ .name = "ons", .item = .int },
    .{ .name = "path", .item = .path },
    .{ .name = "pid", .item = .int },
    .{ .name = "pns", .item = .int },
    .{ .name = "ppid", .item = .int },
    .{ .name = "type", .item = .str },
    .{ .name = "uid", .item = .int },
};

const linux_privileges_fields = [_]ShapeField{
    .{ .name = "ambient", .item = .int, .wrap = .list },
    .{ .name = "bounding", .item = .int, .wrap = .list },
    .{ .name = "effective", .item = .int, .wrap = .list },
    .{ .name = "inheritable", .item = .int, .wrap = .list },
    .{ .name = "last_capability", .item = .int },
    .{ .name = "no_new_privs", .item = .bool },
    .{ .name = "parent_death_signal", .item = .int },
    .{ .name = "permitted", .item = .int, .wrap = .list },
    .{ .name = "securebits", .item = .str, .wrap = .list },
};

const linux_open_file_fields = [_]ShapeField{
    .{ .name = "access", .item = .str },
    .{ .name = "command", .item = .str },
    .{ .name = "dev", .item = .int, .wrap = .optional },
    .{ .name = "fd", .item = .int },
    .{ .name = "fd_label", .item = .str },
    .{ .name = "inode", .item = .int },
    .{ .name = "local", .item = .str },
    .{ .name = "path", .item = .path },
    .{ .name = "pid", .item = .int },
    .{ .name = "protocol", .item = .str },
    .{ .name = "remote", .item = .str },
    .{ .name = "type", .item = .str },
};

/// `LinuxNetConstants`: every field an Int, in record order.
const linux_net_constant_fields = blk: {
    var fields: [linux_net_constants.constants.len]ShapeField = undefined;
    for (linux_net_constants.constants, &fields) |constant, *field| field.* = .{ .name = constant.name, .item = .int };
    break :blk fields;
};

/// `LinuxSocketAddress`, with its fields in record order.
const linux_socket_address_fields = [_]ShapeField{
    .{ .name = "address", .item = .str },
    .{ .name = "family", .item = .str },
    .{ .name = "port", .item = .int },
    .{ .name = "raw", .item = .bytes },
    .{ .name = "scope_id", .item = .int },
};

/// `LinuxAcceptedSocket`, with its fields in record order.
const unix_load_average_fields = [_]ShapeField{
    .{ .name = "fifteen", .item = .float },
    .{ .name = "five", .item = .float },
    .{ .name = "one", .item = .float },
};

const unix_utmp_fields = [_]ShapeField{
    .{ .name = "addr", .item = .str },
    .{ .name = "exit_status", .item = .int },
    .{ .name = "host", .item = .str },
    .{ .name = "id", .item = .str },
    .{ .name = "kind", .item = .str },
    .{ .name = "line", .item = .str },
    .{ .name = "pid", .item = .int },
    .{ .name = "session", .item = .int },
    .{ .name = "termination", .item = .int },
    .{ .name = "time_sec", .item = .int },
    .{ .name = "time_usec", .item = .int },
    .{ .name = "type", .item = .int },
    .{ .name = "user", .item = .str },
};

const unix_child_fields = [_]ShapeField{
    .{ .name = "argv", .item = .str, .wrap = .list },
    .{ .name = "command", .item = .str },
    .{ .name = "detach", .item = .bool },
    .{ .name = "ignore_hup", .item = .bool },
    .{ .name = "new_session", .item = .bool },
    .{ .name = "notify_fd", .item = .int },
    .{ .name = "pid", .item = .int },
};

const unix_child_event_fields = [_]ShapeField{
    .{ .name = "pid", .item = .int },
    .{ .name = "status", .item = .process_status },
};

const unix_pid1_event_fields = [_]ShapeField{
    .{ .name = "children", .shape = &unix_child_event_fields, .wrap = .list },
    .{ .name = "kind", .item = .str },
    .{ .name = "signal", .item = .str },
};

const unix_pid1_shutdown_fields = [_]ShapeField{
    .{ .name = "kill_sent", .item = .int },
    .{ .name = "reaped", .shape = &unix_child_event_fields, .wrap = .list },
    .{ .name = "remaining", .item = .int, .wrap = .list },
    .{ .name = "term_sent", .item = .int },
};

const child_usage_fields = [_]ShapeField{
    .{ .name = "max_rss_bytes", .item = .int },
    .{ .name = "system_ns", .item = .int },
    .{ .name = "user_ns", .item = .int },
};
const unix_kill_all_fields = [_]ShapeField{
    .{ .name = "matched", .item = .int },
    .{ .name = "signaled", .item = .int },
};

const unix_logged_fields = [_]ShapeField{
    .{ .name = "argv", .item = .str, .wrap = .list },
    .{ .name = "command", .item = .str },
    .{ .name = "detach", .item = .bool },
    .{ .name = "ignore_hup", .item = .bool },
    .{ .name = "log_pid", .item = .int },
    .{ .name = "new_session", .item = .bool },
    .{ .name = "pid", .item = .int },
};

const poll_fields = [_]ShapeField{
    .{ .name = "events", .item = .str, .wrap = .list },
    .{ .name = "fd", .item = .int },
};

const unix_pty_fields = [_]ShapeField{
    .{ .name = "master", .item = .int },
    .{ .name = "name", .item = .str },
    .{ .name = "replica", .item = .int },
};

const unix_window_size_fields = [_]ShapeField{
    .{ .name = "cols", .item = .int },
    .{ .name = "rows", .item = .int },
    .{ .name = "xpixel", .item = .int },
    .{ .name = "ypixel", .item = .int },
};

const unix_tty_char_fields = [_]ShapeField{
    .{ .name = "index", .item = .int },
    .{ .name = "name", .item = .str },
    .{ .name = "sane", .item = .int },
};

const unix_tty_flag_fields = [_]ShapeField{
    .{ .name = "field", .item = .str },
    .{ .name = "mask", .item = .int },
    .{ .name = "name", .item = .str },
    .{ .name = "sane", .item = .bool },
    .{ .name = "value", .item = .int },
};

const unix_tty_table_fields = [_]ShapeField{
    .{ .name = "chars", .wrap = .list, .shape = &unix_tty_char_fields },
    .{ .name = "flags", .wrap = .list, .shape = &unix_tty_flag_fields },
    .{ .name = "speeds", .item = .int, .wrap = .list },
};

const linux_accepted_socket_fields = [_]ShapeField{
    .{ .name = "fd", .item = .int },
    .{ .name = "peer", .shape = &linux_socket_address_fields },
};

/// `FsStat`, with its fields in record order.
pub const locale_numeric_fields = [_]ShapeField{
    .{ .name = "decimal_point", .item = .bytes },
    .{ .name = "thousands_separator", .item = .bytes },
};

pub const locale_time_fields = [_]ShapeField{
    .{ .name = "abbreviated_months", .item = .bytes, .wrap = .list },
};

pub const long_double_parsed_fields = [_]ShapeField{
    .{ .name = "consumed", .item = .int },
    .{ .name = "order_key", .item = .str },
    .{ .name = "range_error", .item = .bool },
};

pub const long_double_formatted_fields = [_]ShapeField{
    .{ .name = "consumed", .item = .int },
    .{ .name = "range_error", .item = .bool },
    .{ .name = "text", .item = .str },
};

const process_spawned_fields = [_]ShapeField{
    .{ .name = "argv", .item = .str },
    .{ .name = "command", .item = .str },
    .{ .name = "detach", .item = .bool },
    .{ .name = "ignore_hup", .item = .bool },
    .{ .name = "new_session", .item = .bool },
    .{ .name = "pid", .item = .int },
};

const process_thread_fields = [_]ShapeField{
    .{ .name = "argv", .item = .str },
    .{ .name = "argv0", .item = .str },
    .{ .name = "command", .item = .str },
    .{ .name = "owner_pid", .item = .int },
    .{ .name = "parent_pid", .item = .int },
    .{ .name = "pid", .item = .int },
    .{ .name = "runtime_seconds", .item = .int },
    .{ .name = "start_time", .item = .str },
    .{ .name = "start_time_ms", .item = .int },
    .{ .name = "status", .item = .str },
    .{ .name = "thread_id", .item = .int },
    .{ .name = "thread_name", .item = .str },
    .{ .name = "uid", .item = .int },
    .{ .name = "user", .item = .str },
};

const process_stats_fields = [_]ShapeField{
    .{ .name = "rss_kb", .item = .int },
    .{ .name = "vsz_kb", .item = .int },
};

const process_port_fields = [_]ShapeField{
    .{ .name = "argv", .item = .str },
    .{ .name = "argv0", .item = .str },
    .{ .name = "command", .item = .str },
    .{ .name = "fd", .item = .int },
    .{ .name = "inode", .item = .int },
    .{ .name = "local", .item = .str },
    .{ .name = "local_address", .item = .str },
    .{ .name = "local_port", .item = .int },
    .{ .name = "parent_pid", .item = .int },
    .{ .name = "pid", .item = .int },
    .{ .name = "protocol", .item = .str },
    .{ .name = "remote", .item = .str },
    .{ .name = "remote_address", .item = .str },
    .{ .name = "remote_port", .item = .int },
    .{ .name = "state", .item = .str },
    .{ .name = "uid", .item = .int },
    .{ .name = "user", .item = .str },
};

pub const process_scheduler_fields = [_]ShapeField{
    .{ .name = "deadline_ns", .item = .int },
    .{ .name = "period_ns", .item = .int },
    .{ .name = "policy", .item = .str },
    .{ .name = "priority", .item = .int },
    .{ .name = "reset_on_fork", .item = .bool },
    .{ .name = "runtime_ns", .item = .int },
};

pub const process_scheduler_range_fields = [_]ShapeField{
    .{ .name = "max", .item = .int },
    .{ .name = "min", .item = .int },
};

pub const process_io_priority_fields = [_]ShapeField{
    .{ .name = "class", .item = .str },
    .{ .name = "level", .item = .int },
};

pub const env_text_entry_fields = [_]ShapeField{
    .{ .name = "name", .item = .str },
    .{ .name = "value", .item = .str },
};

pub const env_path_entry_fields = [_]ShapeField{
    .{ .name = "empty", .item = .bool },
    .{ .name = "index", .item = .int },
    .{ .name = "path", .item = .path },
    .{ .name = "raw", .item = .str },
};

pub const cli_token_fields = [_]ShapeField{
    .{ .name = "kind", .item = .str },
    .{ .name = "name", .item = .str },
    .{ .name = "value", .item = .str },
};

pub const rlimit_fields = [_]ShapeField{
    .{ .name = "hard", .item = .int, .wrap = .optional },
    .{ .name = "resource", .item = .str },
    .{ .name = "soft", .item = .int, .wrap = .optional },
};

pub const signal_fields = [_]ShapeField{
    .{ .name = "name", .item = .str },
    .{ .name = "number", .item = .int },
};

pub const system_memory_fields = [_]ShapeField{
    .{ .name = "available", .item = .int },
    .{ .name = "free", .item = .int },
    .{ .name = "swap_free", .item = .int },
    .{ .name = "swap_total", .item = .int },
    .{ .name = "total", .item = .int },
};

pub const system_os_release_fields = [_]ShapeField{
    .{ .name = "id", .item = .str },
    .{ .name = "name", .item = .str },
    .{ .name = "pretty_name", .item = .str },
    .{ .name = "version", .item = .str },
    .{ .name = "version_id", .item = .str },
};

pub const system_execution_units_fields = [_]ShapeField{
    .{ .name = "clock_ticks_per_second", .item = .int },
    .{ .name = "page_size_bytes", .item = .int },
};

pub const uname_fields = [_]ShapeField{
    .{ .name = "machine", .item = .str },
    .{ .name = "nodename", .item = .str },
    .{ .name = "release", .item = .str },
    .{ .name = "sysname", .item = .str },
    .{ .name = "version", .item = .str },
};

pub const path_limits_fields = [_]ShapeField{
    .{ .name = "name_max", .item = .int },
    .{ .name = "path_max", .item = .int },
};

pub const copy_tree_fields = [_]ShapeField{
    .{ .name = "dirs", .item = .int },
    .{ .name = "files", .item = .int },
    .{ .name = "symlinks", .item = .int },
};

const file_identity_fields = [_]ShapeField{
    .{ .name = "dev", .item = .int },
    .{ .name = "ino", .item = .int },
};

pub const removed_manifest_fields = [_]ShapeField{
    .{ .name = "missing", .item = .int },
    .{ .name = "pruned_dirs", .item = .int },
    .{ .name = "removed", .item = .int },
};

pub const filesystem_stats_fields = [_]ShapeField{
    .{ .name = "available_1k", .item = .int },
    .{ .name = "blocks_1k", .item = .int },
    .{ .name = "capacity_percent", .item = .int },
    .{ .name = "used_1k", .item = .int },
};

pub const statvfs_fields = [_]ShapeField{
    .{ .name = "block_size", .item = .int },
    .{ .name = "blocks", .item = .int },
    .{ .name = "blocks_available", .item = .int },
    .{ .name = "blocks_free", .item = .int },
    .{ .name = "files", .item = .int },
    .{ .name = "files_available", .item = .int },
    .{ .name = "files_free", .item = .int },
    .{ .name = "flags", .item = .int },
    .{ .name = "fragment_size", .item = .int },
    .{ .name = "fsid", .item = .int },
    .{ .name = "name_max", .item = .int },
    .{ .name = "nodev", .item = .bool },
    .{ .name = "noexec", .item = .bool },
    .{ .name = "nosuid", .item = .bool },
    .{ .name = "readonly", .item = .bool },
    .{ .name = "type_magic", .item = .int, .wrap = .optional },
};

pub const data_range_fields = [_]ShapeField{
    .{ .name = "length", .item = .int },
    .{ .name = "offset", .item = .int },
};

const root_children_fields = [_]ShapeField{
    .{ .name = "children", .item = .rel_path, .wrap = .list },
    .{ .name = "enumeration_succeeded", .item = .bool },
    .{ .name = "errno", .item = .int, .wrap = .optional },
    .{ .name = "error_kind", .item = .str, .wrap = .optional },
    .{ .name = "state", .item = .str },
};

const root_filesystem_fields = [_]ShapeField{
    .{ .name = "available_bytes", .item = .int, .wrap = .optional },
    .{ .name = "block_size_bytes", .item = .int, .wrap = .optional },
    .{ .name = "errno", .item = .int, .wrap = .optional },
    .{ .name = "error_kind", .item = .str, .wrap = .optional },
    .{ .name = "state", .item = .str },
    .{ .name = "total_bytes", .item = .int, .wrap = .optional },
    .{ .name = "used_bytes", .item = .int, .wrap = .optional },
};

const regular_fields = [_]ShapeField{
    .{ .name = "data", .item = .bytes },
    .{ .name = "dev", .item = .int },
    .{ .name = "gid", .item = .int },
    .{ .name = "ino", .item = .int },
    .{ .name = "kind", .item = .str },
    .{ .name = "mode", .item = .int },
    .{ .name = "nlink", .item = .int },
    .{ .name = "size", .item = .int },
    .{ .name = "uid", .item = .int },
};

pub const stat_fields = [_]ShapeField{
    .{ .name = "atime_ns", .item = .int },
    .{ .name = "birth_ns", .item = .int, .wrap = .optional },
    .{ .name = "blksize", .item = .int },
    .{ .name = "blocks_512", .item = .int },
    .{ .name = "ctime_ns", .item = .int },
    .{ .name = "dev", .item = .int },
    .{ .name = "gid", .item = .int },
    .{ .name = "ino", .item = .int },
    .{ .name = "kind", .item = .str },
    .{ .name = "mode", .item = .int },
    .{ .name = "mtime_ns", .item = .int },
    .{ .name = "nlink", .item = .int },
    .{ .name = "rdev", .item = .int },
    .{ .name = "size", .item = .int },
    .{ .name = "uid", .item = .int },
};

/// `unix.fd_info`'s record, with its fields in record order.
pub const fd_status_fields = [_]ShapeField{
    .{ .name = "access", .item = .str },
    .{ .name = "dev", .item = .int },
    .{ .name = "flags", .item = .str, .wrap = .list },
    .{ .name = "ino", .item = .int },
    .{ .name = "kind", .item = .str },
};

/// `UnixTtyAttrs`, with its fields in record order.
pub const tty_attrs_fields = [_]ShapeField{
    .{ .name = "cflag", .item = .int },
    .{ .name = "control_chars", .item = .int, .wrap = .list },
    .{ .name = "crnl", .item = .bool },
    .{ .name = "echo", .item = .bool },
    .{ .name = "iflag", .item = .int },
    .{ .name = "ispeed", .item = .int },
    .{ .name = "lflag", .item = .int },
    .{ .name = "line", .item = .int },
    .{ .name = "oflag", .item = .int },
    .{ .name = "ospeed", .item = .int },
    .{ .name = "raw", .item = .bool },
};

/// `EnvRawEntry`, with its fields in record order.
pub const env_entry_fields = [_]ShapeField{
    .{ .name = "name", .item = .bytes },
    .{ .name = "value", .item = .bytes },
};

/// `DnsLookup`, with its fields in record order.
pub const dns_record_fields = [_]ShapeField{
    .{ .name = "name", .item = .str },
    .{ .name = "record", .item = .str },
    .{ .name = "ttl", .item = .int },
    .{ .name = "value", .item = .str },
};

/// `DnsHost`, with its fields in record order.
pub const dns_host_fields = [_]ShapeField{
    .{ .name = "addr", .item = .str },
    .{ .name = "family", .item = .str },
    .{ .name = "name", .item = .str },
};

/// An entry of an `FsTree`, with its fields in record order.
const tree_node_fields = [_]ShapeField{
    .{ .name = "allocated", .item = .int },
    .{ .name = "apparent", .item = .int },
    .{ .name = "descendants", .item = .int },
    .{ .name = "error", .item = .str, .wrap = .optional },
    .{ .name = "id", .item = .int },
    .{ .name = "kind", .item = .str },
    .{ .name = "modified", .item = .int, .wrap = .optional },
    .{ .name = "name", .item = .bytes },
    .{ .name = "nlink", .item = .int },
    .{ .name = "parent", .item = .int, .wrap = .optional },
    .{ .name = "state", .item = .str },
};

const tree_removal_fields = [_]ShapeField{
    .{ .name = "allocated", .item = .int },
    .{ .name = "apparent", .item = .int },
    .{ .name = "entries", .item = .int },
    .{ .name = "skipped", .item = .int, .wrap = .list },
};

const tree_summary_fields = [_]ShapeField{
    .{ .name = "aliases", .item = .int },
    .{ .name = "entries", .item = .int },
    .{ .name = "mounts", .item = .int },
    .{ .name = "unread", .item = .int },
};

const tree_removed_fields = [_]ShapeField{
    .{ .name = "failed", .item = .int },
    .{ .name = "failure", .item = .str, .wrap = .optional },
    .{ .name = "removed", .item = .int },
    .{ .name = "skipped", .item = .int },
    .{ .name = "tree", .item = .fs_tree },
};

/// An entry that `fs.discover` found, with its fields in record order.
const found_entry_fields = [_]ShapeField{
    .{ .name = "error", .item = .str, .wrap = .optional },
    .{ .name = "kind", .item = .str },
    .{ .name = "path", .item = .path },
};

/// `process.capture`'s record, with its fields in record order.
pub const process_captured_fields = [_]ShapeField{
    .{ .name = "status", .item = .process_status },
    .{ .name = "stderr", .item = .bytes },
    .{ .name = "stdout", .item = .bytes },
};

/// `MeasuredCommand`, with its fields in record order.
pub const measured_command_fields = [_]ShapeField{
    .{ .name = "duration_ms", .item = .int },
    .{ .name = "status", .item = .process_status },
    .{ .name = "system_ns", .item = .int },
    .{ .name = "user_ns", .item = .int },
    .{ .name = "wall_ns", .item = .int },
};

/// `ssh.info`'s record, with its fields in record order.
pub const ssh_info_fields = [_]ShapeField{
    .{ .name = "cipher_client_to_server", .item = .str },
    .{ .name = "cipher_server_to_client", .item = .str },
    .{ .name = "host", .item = .str },
    .{ .name = "host_key", .item = .str },
    .{ .name = "host_key_algorithm", .item = .str },
    .{ .name = "kex", .item = .str },
    .{ .name = "port", .item = .int },
    .{ .name = "usable", .item = .bool },
    .{ .name = "user", .item = .str },
};

/// `ssh.exec`'s record, with its fields in record order.
pub const ssh_exec_fields = [_]ShapeField{
    .{ .name = "exit_code", .item = .int },
    .{ .name = "missing", .item = .bool },
    .{ .name = "signal", .item = .str },
    .{ .name = "stderr", .item = .bytes },
    .{ .name = "stdout", .item = .bytes },
};

/// `TestContext`, with its fields in record order.
const test_context_fields = [_]ShapeField{
    .{ .name = "core_dir", .item = .path },
    .{ .name = "file", .item = .path },
    .{ .name = "name", .item = .str },
    .{ .name = "temp_root", .item = .path },
    .{ .name = "xsh_bin", .item = .path },
};

/// `TestCall`, with its fields in record order.
/// `net.pool`'s record, with its fields in record order.
const net_pool_fields = [_]ShapeField{
    .{ .name = "idle_timeout_ms", .item = .int },
    .{ .name = "max_idle_per_host", .item = .int },
    .{ .name = "name", .item = .str },
};

/// Whether `ty` is a batch's `List[Result[NetResponse]]`.
fn isResponseResults(view: types.RuntimeView, ty: types.Type, include_body: bool) bool {
    const list = view.desc(ty);
    if (list != .list) return false;
    const item = view.desc(list.list);
    return item == .result and host_http.matchesResponse(view, item.result, include_body);
}

const test_call_fields = [_]ShapeField{
    .{ .name = "args", .item = .erased_record },
    .{ .name = "op", .item = .str },
};

const regex_match_fields = [_]ShapeField{
    .{ .name = "end", .item = .int },
    .{ .name = "start", .item = .int },
};

const regex_found_fields = [_]ShapeField{
    .{ .name = "end", .item = .int },
    .{ .name = "start", .item = .int },
    .{ .name = "text", .item = .str },
};

fn shapeType(fields: []const ShapeField, table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    const entries = try arena.alloc(types.Field, fields.len);
    for (fields, entries) |field, *entry| {
        const item = if (field.shape) |shape| try shapeType(shape, table, arena) else field.item;
        entry.* = .{ .name = field.name, .ty = switch (field.wrap) {
            .plain => item,
            .optional => try table.optional(arena, item),
            .list => try table.list(arena, item),
        } };
    }
    return (try table.record(arena, entries)).?;
}

pub const mount_fields = [_]ShapeField{
    .{ .name = "available_1k", .item = .int },
    .{ .name = "blocks_1k", .item = .int },
    .{ .name = "capacity_percent", .item = .int },
    .{ .name = "device", .item = .int },
    .{ .name = "files", .item = .int },
    .{ .name = "files_capacity_percent", .item = .int },
    .{ .name = "files_free", .item = .int },
    .{ .name = "files_used", .item = .int },
    .{ .name = "filesystem", .item = .str },
    .{ .name = "fstype", .item = .str },
    .{ .name = "mounted_on", .item = .path },
    .{ .name = "readonly", .item = .bool },
    .{ .name = "used_1k", .item = .int },
};

const process_entry_fields = [_]ShapeField{
    .{ .name = "argv", .item = .str },
    .{ .name = "argv0", .item = .str },
    .{ .name = "command", .item = .str },
    .{ .name = "cpu_ticks", .item = .int, .wrap = .optional },
    .{ .name = "nice", .item = .int, .wrap = .optional },
    .{ .name = "parent_pid", .item = .int },
    .{ .name = "pgrp", .item = .int, .wrap = .optional },
    .{ .name = "pid", .item = .int },
    .{ .name = "priority", .item = .int, .wrap = .optional },
    .{ .name = "processor", .item = .int, .wrap = .optional },
    .{ .name = "rss_bytes", .item = .int, .wrap = .optional },
    .{ .name = "runtime_seconds", .item = .int },
    .{ .name = "session", .item = .int, .wrap = .optional },
    .{ .name = "start_ticks", .item = .int, .wrap = .optional },
    .{ .name = "start_time", .item = .str },
    .{ .name = "start_time_ms", .item = .int },
    .{ .name = "status", .item = .str },
    .{ .name = "system_ticks", .item = .int, .wrap = .optional },
    .{ .name = "thread_count", .item = .int, .wrap = .optional },
    .{ .name = "ticks_per_second", .item = .int, .wrap = .optional },
    .{ .name = "tty", .item = .str, .wrap = .optional },
    .{ .name = "tty_number", .item = .int, .wrap = .optional },
    .{ .name = "uid", .item = .int },
    .{ .name = "user", .item = .str },
    .{ .name = "user_ticks", .item = .int, .wrap = .optional },
    .{ .name = "vsize_bytes", .item = .int, .wrap = .optional },
};

const temp_file_fields = [_]ShapeField{
    .{ .name = "path", .item = .path },
    .{ .name = "root", .item = .fs_root },
};

const copy_file_fields = [_]ShapeField{
    .{ .name = "bytes", .item = .int },
    .{ .name = "destination_replaced", .item = .bool },
    .{ .name = "hole_bytes", .item = .int },
    .{ .name = "method", .item = .str },
};
const copy_file_errors = [_][]const u8{ "offload_error", "reflink_error" };

fn copyFileType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    const entries = try arena.alloc(types.Field, copy_file_fields.len + copy_file_errors.len);
    for (copy_file_fields, entries[0..copy_file_fields.len]) |field, *entry| entry.* = .{ .name = field.name, .ty = field.item };
    const failure = try table.optional(arena, try table.errorValue(arena));
    for (copy_file_errors, entries[copy_file_fields.len..]) |name, *entry| entry.* = .{ .name = name, .ty = failure };
    return (try table.record(arena, entries)).?;
}

fn matchesCopyFile(view: anytype, ty: types.Type) bool {
    const record = view.desc(ty);
    if (record != .record or record.record.len != copy_file_fields.len + copy_file_errors.len) return false;
    for (copy_file_fields, record.record[0..copy_file_fields.len]) |field, entry| {
        if (!std.mem.eql(u8, entry.name, field.name) or entry.ty != field.item) return false;
    }
    for (copy_file_errors, record.record[copy_file_fields.len..]) |name, entry| {
        if (!std.mem.eql(u8, entry.name, name) or !view.isOptional(entry.ty) or view.desc(view.present(entry.ty)) != .failure) return false;
    }
    return true;
}

fn matchesShape(fields: []const ShapeField, view: anytype, ty: types.Type) bool {
    const record = view.desc(ty);
    if (record != .record or record.record.len != fields.len) return false;
    for (fields, record.record) |field, entry| {
        if (!std.mem.eql(u8, entry.name, field.name)) return false;
        if (field.shape) |shape| {
            const item = switch (field.wrap) {
                .plain => entry.ty,
                .list => if (view.desc(entry.ty) == .list) view.desc(entry.ty).list else return false,
                .optional => return false,
            };
            if (!matchesShape(shape, view, item)) return false;
            continue;
        }
        const matches = switch (field.wrap) {
            .plain => entry.ty == field.item,
            .optional => view.isOptional(entry.ty) and view.present(entry.ty) == field.item,
            .list => view.desc(entry.ty) == .list and view.desc(entry.ty).list == field.item,
        };
        if (!matches) return false;
    }
    return true;
}

const elf_tag_fields = [_]ShapeField{
    .{ .name = "tag", .item = .str },
    .{ .name = "value", .item = .int },
};

const elf_info_fields = [_]ShapeField{
    .{ .name = "class", .item = .str },
    .{ .name = "dynamic_tags", .shape = &elf_tag_fields, .wrap = .list },
    .{ .name = "endian", .item = .str },
    .{ .name = "flags", .item = .str, .wrap = .list },
    .{ .name = "interpreter", .item = .str },
    .{ .name = "machine", .item = .str },
    .{ .name = "needed", .item = .str, .wrap = .list },
    .{ .name = "os_abi", .item = .str },
    .{ .name = "path", .item = .path },
    .{ .name = "rpath", .item = .str },
    .{ .name = "runpath", .item = .str },
    .{ .name = "soname", .item = .str },
    .{ .name = "type", .item = .str },
};

const yaml_node_fields = [_]ShapeField{
    .{ .name = "column", .item = .int },
    .{ .name = "end_column", .item = .int },
    .{ .name = "end_line", .item = .int },
    .{ .name = "entries", .wrap = .list, .shape = &.{
        .{ .name = "key", .item = .int },
        .{ .name = "value", .item = .int },
    } },
    .{ .name = "items", .item = .int, .wrap = .list },
    .{ .name = "kind", .item = .str },
    .{ .name = "line", .item = .int },
    .{ .name = "style", .item = .str },
    .{ .name = "text", .item = .str },
};

const yaml_source_fields = [_]ShapeField{
    .{ .name = "anchor", .item = .str, .wrap = .optional },
} ++ yaml_node_fields[0..8].* ++ [_]ShapeField{
    .{ .name = "tag", .item = .str, .wrap = .optional },
    .{ .name = "target", .item = .int, .wrap = .optional },
} ++ yaml_node_fields[8..].*;

const diff_result_fields = [_]ShapeField{
    .{ .name = "files", .item = .int },
    .{ .name = "hunks", .item = .int },
    .{ .name = "text", .item = .str },
};

const codec_format_fields = [_]ShapeField{
    .{ .name = "identifier", .item = .str },
    .{ .name = "lexical_typing", .item = .bool },
    .{ .name = "sequence", .item = .bool },
    .{ .name = "single", .item = .bool },
};

const syntax_snapshot_fields = [_]ShapeField{
    .{ .name = "diagnostics", .wrap = .list, .shape = &syntax_diagnostic_fields },
    .{ .name = "findings", .wrap = .list, .shape = &syntax_finding_fields },
};

const syntax_diagnostic_fields = [_]ShapeField{
    .{ .name = "code", .item = .str, .wrap = .optional },
    .{ .name = "end", .item = .int, .wrap = .optional },
    .{ .name = "message", .item = .str },
    .{ .name = "severity", .item = .str },
    .{ .name = "start", .item = .int, .wrap = .optional },
};

const syntax_finding_fields = [_]ShapeField{
    .{ .name = "end", .item = .int },
    .{ .name = "import_binding", .item = .str, .wrap = .optional },
    .{ .name = "kind", .item = .str },
    .{ .name = "name", .item = .str, .wrap = .optional },
    .{ .name = "start", .item = .int },
};

const patch_result_fields = [_]ShapeField{
    .{ .name = "files", .item = .int },
    .{ .name = "hunks", .item = .int },
};

/// A standard record named in a type position, such as `NetResponse`.
const linux_records = [_]struct { name: []const u8, fields: []const ShapeField }{
    .{ .name = "LinuxAcceptedSocket", .fields = &linux_accepted_socket_fields },
    .{ .name = "LinuxAtaResult", .fields = &linux_ata_result_fields },
    .{ .name = "LinuxAtaSmartStatus", .fields = &linux_ata_smart_status_fields },
    .{ .name = "LinuxBlkid", .fields = &linux_blkid_fields },
    .{ .name = "LinuxBlockDevice", .fields = &linux_block_devices_fields },
    .{ .name = "LinuxBlockdevInfo", .fields = &linux_blockdev_info_fields },
    .{ .name = "LinuxControlMessage", .fields = &linux_control_message_fields },
    .{ .name = "LinuxCpuSample", .fields = &linux_cpu_sample_fields },
    .{ .name = "LinuxDiskSample", .fields = &linux_disk_sample_fields },
    .{ .name = "LinuxDiskUsage", .fields = &linux_disk_usage_fields },
    .{ .name = "LinuxFileAttrs", .fields = &linux_file_attrs_fields },
    .{ .name = "LinuxFsck", .fields = &linux_fsck_fields },
    .{ .name = "LinuxLoopDevice", .fields = &linux_loop_list_fields },
    .{ .name = "LinuxMemInfo", .fields = &linux_memory_sample_fields },
    .{ .name = "LinuxModinfo", .fields = &linux_modinfo_fields },
    .{ .name = "LinuxModule", .fields = &linux_module_fields },
    .{ .name = "LinuxModuleParam", .fields = &linux_module_param_fields },
    .{ .name = "LinuxModulePlan", .fields = &linux_module_plan_fields },
    .{ .name = "LinuxNamespace", .fields = &linux_namespace_fields },
    .{ .name = "LinuxNetConstants", .fields = &linux_net_constant_fields },
    .{ .name = "LinuxNetlinkAck", .fields = &linux_netlink_ack_fields },
    .{ .name = "LinuxNetlinkAttribute", .fields = &linux_netlink_attribute_fields },
    .{ .name = "LinuxNetlinkMessage", .fields = &linux_netlink_message_fields },
    .{ .name = "LinuxNetworkAddress", .fields = &linux_network_address_fields },
    .{ .name = "LinuxNetworkDump", .fields = &linux_network_dump_fields },
    .{ .name = "LinuxNetworkIssue", .fields = &linux_network_issue_fields },
    .{ .name = "LinuxNetworkLink", .fields = &linux_network_link_fields },
    .{ .name = "LinuxNetworkNexthop", .fields = &linux_network_nexthop_fields },
    .{ .name = "LinuxNetworkRoute", .fields = &linux_network_route_fields },
    .{ .name = "LinuxNetworkRule", .fields = &linux_network_rule_fields },
    .{ .name = "LinuxNvmeCommand", .fields = &linux_nvme_command_fields },
    .{ .name = "LinuxOpenFile", .fields = &linux_open_file_fields },
    .{ .name = "LinuxPartition", .fields = &linux_partition_fields },
    .{ .name = "LinuxPartitionTable", .fields = &linux_partition_table_fields },
    .{ .name = "LinuxPrivileges", .fields = &linux_privileges_fields },
    .{ .name = "LinuxProcessSample", .fields = &linux_process_sample_fields },
    .{ .name = "LinuxReceivedMessage", .fields = &linux_received_message_fields },
    .{ .name = "LinuxRfkill", .fields = &linux_rfkill_list_fields },
    .{ .name = "LinuxSample", .fields = &linux_sample_fields },
    .{ .name = "LinuxSgIo", .fields = &linux_sg_io_fields },
    .{ .name = "LinuxSocketAddress", .fields = &linux_socket_address_fields },
    .{ .name = "LinuxStorageCandidate", .fields = &linux_storage_candidate_fields },
    .{ .name = "LinuxSystemVSemaphoreElement", .fields = &linux_semaphore_element_fields },
    .{ .name = "LinuxUevent", .fields = &linux_uevent_stream_fields },
};

/// The other standard records are what a call returns, or the items of its list or stream.
const output_records = std.StaticStringMap(Output).initComptime(.{
    .{ "ElfInfo", .elf_info },
    .{ "EnvEntry", .env_list },
    .{ "EnvPathEntry", .env_path_entries },
    .{ "EnvRawEntry", .env_entries },
    .{ "FsCopyFileResult", .copy_file },
    .{ "FsCopyTreeResult", .copy_tree },
    .{ "FsDataRange", .data_ranges },
    .{ "FsFilesystemStats", .filesystem_stats },
    .{ "FsRemoveManifestResult", .removed_manifest },
    .{ "FsRootChildrenResult", .root_children },
    .{ "FsRootFilesystemStats", .root_filesystem_stats },
    .{ "FsRootRegularRead", .regular_file },
    .{ "FsStatvfs", .statvfs },
    .{ "Group", .group_record },
    .{ "ProcessIoPriority", .process_io_priority },
    .{ "ProcessScheduler", .process_scheduler },
    .{ "ProcessSchedulerRange", .process_scheduler_range },
    .{ "Rlimit", .rlimit },
    .{ "Signal", .signals },
    .{ "Spawn", .process_spawned },
    .{ "SystemExecutionUnits", .system_execution_units },
    .{ "SystemMemory", .system_memory },
    .{ "SystemOsRelease", .system_os_release },
    .{ "TestCall", .test_calls },
    .{ "TimeCalendar", .calendar },
    .{ "Uname", .uname },
    .{ "UnixLoadAverage", .unix_load_average },
    .{ "UnixWindowSize", .unix_window_size },
    .{ "User", .user_record },
});

pub fn standardRecord(name: []const u8, table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!?types.Type {
    const identity: ?[]const ShapeField = if (std.mem.eql(u8, name, "UnixId")) &unix_id_fields else if (std.mem.eql(u8, name, "UnixGroupId")) &unix_group_id_fields else null;
    if (identity) |fields| {
        const record = try shapeType(fields, table, arena);
        return record;
    }
    if (std.mem.eql(u8, name, "ProcessThread")) {
        const thread = try shapeType(&process_thread_fields, table, arena);
        return thread;
    }
    if (std.mem.eql(u8, name, "ProcessPort")) {
        const port = try shapeType(&process_port_fields, table, arena);
        return port;
    }
    if (std.mem.eql(u8, name, "ProcessEntry")) {
        const entry = try shapeType(&process_entry_fields, table, arena);
        return entry;
    }
    if (std.mem.eql(u8, name, "UnixPty")) {
        const record = try shapeType(&unix_pty_fields, table, arena);
        return record;
    }
    const tty_shape: ?[]const ShapeField = if (std.mem.eql(u8, name, "UnixTtyTable")) &unix_tty_table_fields else if (std.mem.eql(u8, name, "UnixTtyFlag")) &unix_tty_flag_fields else if (std.mem.eql(u8, name, "UnixTtyChar")) &unix_tty_char_fields else null;
    if (tty_shape) |fields| {
        const record = try shapeType(fields, table, arena);
        return record;
    }
    if (std.mem.eql(u8, name, "UnixUtmp")) {
        const record = try shapeType(&unix_utmp_fields, table, arena);
        return record;
    }
    if (std.mem.eql(u8, name, "UnixTtyAttrs")) {
        const record = try shapeType(&tty_attrs_fields, table, arena);
        return record;
    }
    if (std.mem.eql(u8, name, "UnixSpawnedChild")) {
        const shape = try shapeType(&unix_child_fields, table, arena);
        return shape;
    }
    const lifecycle: ?[]const ShapeField = if (std.mem.eql(u8, name, "UnixChildEvent")) &unix_child_event_fields else if (std.mem.eql(u8, name, "UnixPid1Event")) &unix_pid1_event_fields else if (std.mem.eql(u8, name, "UnixPid1Shutdown")) &unix_pid1_shutdown_fields else if (std.mem.eql(u8, name, "UnixKillAllResult")) &unix_kill_all_fields else null;
    if (lifecycle) |fields| {
        const record = try shapeType(fields, table, arena);
        return record;
    }
    if (std.mem.eql(u8, name, "UnixLoggedProcessGroup")) {
        const shape = try shapeType(&unix_logged_fields, table, arena);
        return shape;
    }
    if (std.mem.eql(u8, name, "UnixPollEntry")) {
        const shape = try shapeType(&poll_fields, table, arena);
        return shape;
    }
    if (std.mem.eql(u8, name, "YamlNode")) {
        const shape = try shapeType(&yaml_node_fields, table, arena);
        return shape;
    }
    if (std.mem.eql(u8, name, "YamlSourceNode")) {
        const shape = try shapeType(&yaml_source_fields, table, arena);
        return shape;
    }
    if (std.mem.eql(u8, name, "DiffResult")) {
        const record = try shapeType(&diff_result_fields, table, arena);
        return record;
    }
    if (std.mem.eql(u8, name, "PatchResult")) {
        const record = try shapeType(&patch_result_fields, table, arena);
        return record;
    }
    if (std.mem.eql(u8, name, "MimeInfo")) {
        const record = try host_mime.infoType(table, arena);
        return record;
    }
    if (std.mem.eql(u8, name, "MimeParse")) {
        const record = try host_mime.parseType(table, arena);
        return record;
    }
    if (std.mem.eql(u8, name, "MeasuredCommand")) {
        const measured = try shapeType(&measured_command_fields, table, arena);
        return measured;
    }
    if (std.mem.eql(u8, name, "NetHeader")) {
        const header = try host_http.headerType(table, arena);
        return header;
    }
    if (std.mem.eql(u8, name, "NetResponse")) {
        const response = try host_http.responseType(table, arena, true);
        return response;
    }
    if (std.mem.eql(u8, name, "FsEntry")) {
        const entry = try fs_root_contract.record(fs_root_contract.MetadataField, table, arena);
        return entry;
    }
    if (std.mem.eql(u8, name, "FsMount")) {
        const mount = try shapeType(&mount_fields, table, arena);
        return mount;
    }
    if (std.mem.eql(u8, name, "FsStat")) {
        const stat = try shapeType(&stat_fields, table, arena);
        return stat;
    }
    if (std.mem.eql(u8, name, "DnsLookup")) {
        const answer = try shapeType(&dns_record_fields, table, arena);
        return answer;
    }
    if (std.mem.eql(u8, name, "DnsHost")) {
        const address = try shapeType(&dns_host_fields, table, arena);
        return address;
    }
    if (std.mem.eql(u8, name, "NetPool")) {
        const pool = try shapeType(&net_pool_fields, table, arena);
        return pool;
    }
    for (linux_records) |record| {
        if (std.mem.eql(u8, name, record.name)) {
            const shape = try shapeType(record.fields, table, arena);
            return shape;
        }
    }
    if (output_records.get(name)) |output| {
        const returned = try outputType(output, table, arena);
        return switch (table.desc(returned)) {
            .list, .stream => |item| item,
            else => returned,
        };
    }
    return null;
}

/// The payload type of an operation before any `Result` wrapping.
pub fn outputType(output: Output, table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    return switch (output) {
        inline .unit, .process_status, .int, .float, .bool, .path, .bytes, .str, .duration, .command, .fs_root, .fs_lock, .fs_file, .fs_tree, .process_handle, .ssh_session, .net_job, .tcp_listener, .tcp_connection, .udp_socket, .http_stream, .regex, .digest => |scalar| @field(types.Type, @tagName(scalar)),
        .tree_nodes => table.list(arena, try shapeType(&tree_node_fields, table, arena)),
        .tree_removal => shapeType(&tree_removal_fields, table, arena),
        .tree_summary => shapeType(&tree_summary_fields, table, arena),
        .tree_removed => shapeType(&tree_removed_fields, table, arena),
        .found_entries => table.list(arena, try shapeType(&found_entry_fields, table, arena)),
        .process_captured => shapeType(&process_captured_fields, table, arena),
        .measured_command => shapeType(&measured_command_fields, table, arena),
        .ssh_sessions => table.list(arena, try table.typedResult(arena, .ssh_session, try host_ssh.family(table, arena))),
        .ssh_info => shapeType(&ssh_info_fields, table, arena),
        .ssh_exec => shapeType(&ssh_exec_fields, table, arena),
        .ssh_certainty => host_ssh.certaintyType(table, arena),
        .uname => shapeType(&uname_fields, table, arena),
        .path_limits => shapeType(&path_limits_fields, table, arena),
        .copy_tree => shapeType(&copy_tree_fields, table, arena),
        .removed_manifest => shapeType(&removed_manifest_fields, table, arena),
        .file_identity => shapeType(&file_identity_fields, table, arena),
        .statvfs => shapeType(&statvfs_fields, table, arena),
        .filesystem_stats => shapeType(&filesystem_stats_fields, table, arena),
        .copy_file => copyFileType(table, arena),
        .temp_file => shapeType(&temp_file_fields, table, arena),
        .mount => shapeType(&mount_fields, table, arena),
        .mounts => table.stream(arena, try shapeType(&mount_fields, table, arena)),
        .data_ranges => table.list(arena, try shapeType(&data_range_fields, table, arena)),
        .calendar => shapeType(&calendar_fields, table, arena),
        .bytes_comparison => shapeType(&bytes_comparison_fields, table, arena),
        .bytes_copy => shapeType(&bytes_copy_fields, table, arena),
        .hash_checksum => shapeType(&hash_checksum_fields, table, arena),
        .checksum_line => shapeType(&checksum_line_fields, table, arena),
        .stat => shapeType(&stat_fields, table, arena),
        .regular_file => shapeType(&regular_fields, table, arena),
        .root_children => shapeType(&root_children_fields, table, arena),
        .root_filesystem_stats => shapeType(&root_filesystem_fields, table, arena),
        .metadata => fs_root_contract.record(fs_root_contract.MetadataField, table, arena),
        .fd_status => shapeType(&fd_status_fields, table, arena),
        .tty_attrs => shapeType(&tty_attrs_fields, table, arena),
        .env_entries => table.list(arena, try shapeType(&env_entry_fields, table, arena)),
        .str_list => table.list(arena, .str),
        .bytes_list => table.list(arena, .bytes),
        .byte_stream => table.stream(arena, .bytes),
        .path_list => table.list(arena, .path),
        .regex_matches => table.list(arena, try shapeType(&regex_match_fields, table, arena)),
        .regex_found => table.list(arena, try shapeType(&regex_found_fields, table, arena)),
        .regex_captures => table.list(arena, try table.optional(arena, try shapeType(&regex_match_fields, table, arena))),
        .directory_entries => table.stream(arena, try fs_root_contract.record(fs_root_contract.MetadataField, table, arena)),
        .dns_records => table.list(arena, try shapeType(&dns_record_fields, table, arena)),
        .dns_hosts => table.list(arena, try shapeType(&dns_host_fields, table, arena)),
        .optional_status => table.optional(arena, .process_status),
        .optional_path => table.optional(arena, .path),
        .optional_str => table.optional(arena, .str),
        .optional_int => table.optional(arena, .int),
        .optional_bytes => table.optional(arena, .bytes),
        .archive_entries => table.stream(arena, try archive_list.entryType(table, arena)),
        .net_response => host_http.responseType(table, arena, true),
        .net_transfer => host_http.responseType(table, arena, false),
        .net_responses => table.list(arena, try table.result(arena, try host_http.responseType(table, arena, true))),
        .net_transfers => table.list(arena, try table.result(arena, try host_http.responseType(table, arena, false))),
        .net_pool => shapeType(&net_pool_fields, table, arena),
        .test_calls => table.list(arena, try shapeType(&test_call_fields, table, arena)),
        .user_record => shapeType(&user_record_fields, table, arena),
        .group_record => shapeType(&group_record_fields, table, arena),
        .unix_id => shapeType(&unix_id_fields, table, arena),
        .int_list => table.list(arena, .int),
        .linux_file_attrs => shapeType(&linux_file_attrs_fields, table, arena),
        .linux_partition_table => shapeType(&linux_partition_table_fields, table, arena),
        .linux_semaphore_element => shapeType(&linux_semaphore_element_fields, table, arena),
        .linux_sample => shapeType(&linux_sample_fields, table, arena),
        .linux_namespaces => table.list(arena, try shapeType(&linux_namespace_fields, table, arena)),
        .udp_received => shapeType(&udp_received_fields, table, arena),
        .net_headers => table.list(arena, try shapeType(&net_header_fields, table, arena)),
        .net_ready => shapeType(&net_ready_fields, table, arena),
        .net_request_head => table.optional(arena, try shapeType(&net_request_head_fields, table, arena)),
        .linux_received_message => shapeType(&linux_received_message_fields, table, arena),
        .linux_netlink_messages => table.list(arena, try shapeType(&linux_netlink_message_fields, table, arena)),
        .linux_netlink_ack => shapeType(&linux_netlink_ack_fields, table, arena),
        .linux_network_dump => shapeType(&linux_network_dump_fields, table, arena),
        .uint => .uint,
        .linux_sg_io => shapeType(&linux_sg_io_fields, table, arena),
        .linux_ata_result => shapeType(&linux_ata_result_fields, table, arena),
        .linux_ata_smart_status => shapeType(&linux_ata_smart_status_fields, table, arena),
        .linux_nvme_command => shapeType(&linux_nvme_command_fields, table, arena),
        .linux_block_signatures => table.list(arena, try shapeType(&linux_block_signatures_fields, table, arena)),
        .linux_blockdev_info => shapeType(&linux_blockdev_info_fields, table, arena),
        .linux_uevent_stream => table.stream(arena, try shapeType(&linux_uevent_stream_fields, table, arena)),
        .linux_block_devices => table.stream(arena, try shapeType(&linux_block_devices_fields, table, arena)),
        .linux_rfkill_list => table.stream(arena, try shapeType(&linux_rfkill_list_fields, table, arena)),
        .linux_loop_list => table.stream(arena, try shapeType(&linux_loop_list_fields, table, arena)),
        .linux_blkid => shapeType(&linux_blkid_fields, table, arena),
        .linux_fsck => shapeType(&linux_fsck_fields, table, arena),
        .linux_storage_candidates => table.list(arena, try shapeType(&linux_storage_candidate_fields, table, arena)),
        .linux_privileges => shapeType(&linux_privileges_fields, table, arena),
        .linux_open_files => table.stream(arena, try shapeType(&linux_open_file_fields, table, arena)),
        .linux_net_constants => shapeType(&linux_net_constant_fields, table, arena),
        .linux_socket_address => shapeType(&linux_socket_address_fields, table, arena),
        .linux_accepted_socket => shapeType(&linux_accepted_socket_fields, table, arena),
        .system_memory => shapeType(&system_memory_fields, table, arena),
        .system_os_release => shapeType(&system_os_release_fields, table, arena),
        .system_execution_units => shapeType(&system_execution_units_fields, table, arena),
        .signals => table.list(arena, try shapeType(&signal_fields, table, arena)),
        .locale_numeric => shapeType(&locale_numeric_fields, table, arena),
        .locale_time => shapeType(&locale_time_fields, table, arena),
        .long_double_parsed => shapeType(&long_double_parsed_fields, table, arena),
        .long_double_formatted => shapeType(&long_double_formatted_fields, table, arena),
        .rlimit => shapeType(&rlimit_fields, table, arena),
        .rlimits => table.list(arena, try shapeType(&rlimit_fields, table, arena)),
        .process_spawned => shapeType(&process_spawned_fields, table, arena),
        .process_list => table.stream(arena, try shapeType(&process_entry_fields, table, arena)),
        .process_threads => table.stream(arena, try shapeType(&process_thread_fields, table, arena)),
        .process_stats => shapeType(&process_stats_fields, table, arena),
        .process_ports => table.stream(arena, try shapeType(&process_port_fields, table, arena)),
        .process_scheduler => shapeType(&process_scheduler_fields, table, arena),
        .process_scheduler_range => shapeType(&process_scheduler_range_fields, table, arena),
        .process_io_priority => shapeType(&process_io_priority_fields, table, arena),
        .env_list => table.list(arena, try shapeType(&env_text_entry_fields, table, arena)),
        .env_path_entries => table.list(arena, try shapeType(&env_path_entry_fields, table, arena)),
        .cli_tokens => table.list(arena, try shapeType(&cli_token_fields, table, arena)),
        .linux_meminfo => shapeType(&linux_memory_sample_fields, table, arena),
        .linux_modules => table.stream(arena, try shapeType(&linux_module_fields, table, arena)),
        .linux_dmesg => table.stream(arena, .str),
        .linux_disk_usage => table.stream(arena, try shapeType(&linux_disk_usage_fields, table, arena)),
        .linux_modinfo => shapeType(&linux_modinfo_fields, table, arena),
        .linux_module_plan => table.list(arena, try shapeType(&linux_module_plan_fields, table, arena)),
        .unix_load_average => shapeType(&unix_load_average_fields, table, arena),
        .unix_utmp_records => table.list(arena, try shapeType(&unix_utmp_fields, table, arena)),
        .poll_entries => table.list(arena, try shapeType(&poll_fields, table, arena)),
        .unix_child => shapeType(&unix_child_fields, table, arena),
        .unix_logged => shapeType(&unix_logged_fields, table, arena),
        .unix_child_events => table.stream(arena, try shapeType(&unix_child_event_fields, table, arena)),
        .unix_pid1_event => shapeType(&unix_pid1_event_fields, table, arena),
        .unix_pid1_shutdown => shapeType(&unix_pid1_shutdown_fields, table, arena),
        .child_usage => shapeType(&child_usage_fields, table, arena),
        .unix_kill_all => shapeType(&unix_kill_all_fields, table, arena),
        .unix_pty => shapeType(&unix_pty_fields, table, arena),
        .unix_window_size => shapeType(&unix_window_size_fields, table, arena),
        .unix_tty_table => shapeType(&unix_tty_table_fields, table, arena),
        .any => .any,
        .elf_info => shapeType(&elf_info_fields, table, arena),
        .mime_info => table.optional(arena, try host_mime.infoType(table, arena)),
        .mime_parse => host_mime.parseType(table, arena),
        .yaml_documents, .yaml_source_documents => table.list(arena, try table.list(arena, try shapeType(if (output == .yaml_documents) &yaml_node_fields else &yaml_source_fields, table, arena))),
        .diff_result => shapeType(&diff_result_fields, table, arena),
        .patch_result => shapeType(&patch_result_fields, table, arena),
        .record => .erased_record,
        .codec_sequence => table.stream(arena, try table.typedResult(arena, .any, try codec_sequence.errorType(table, arena))),
        .codec_formats => table.list(arena, try shapeType(&codec_format_fields, table, arena)),
        .syntax_snapshot => shapeType(&syntax_snapshot_fields, table, arena),
    };
}

/// The type a call returns: its payload, in a Result when it is fallible.
pub fn resultType(signature: Signature, table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    const payload = try outputType(signature.output, table, arena);
    if (!signature.fallible) return payload;
    if (signature.readsCodec()) _ = try codec_sequence.errorType(table, arena);
    return signature.failure.resultType(payload, table, arena);
}

pub fn matchesOutput(output: Output, view: types.RuntimeView, ty: types.Type) bool {
    return switch (output) {
        inline .unit, .process_status, .int, .float, .bool, .path, .bytes, .str, .duration, .command, .fs_root, .fs_lock, .fs_file, .fs_tree, .process_handle, .ssh_session, .net_job, .tcp_listener, .tcp_connection, .udp_socket, .http_stream, .regex, .digest => |scalar| ty == @field(types.Type, @tagName(scalar)),
        .tree_nodes => view.desc(ty) == .list and matchesShape(&tree_node_fields, view, view.desc(ty).list),
        .tree_removal => matchesShape(&tree_removal_fields, view, ty),
        .tree_summary => matchesShape(&tree_summary_fields, view, ty),
        .tree_removed => matchesShape(&tree_removed_fields, view, ty),
        .found_entries => view.desc(ty) == .list and matchesShape(&found_entry_fields, view, view.desc(ty).list),
        .process_captured => matchesShape(&process_captured_fields, view, ty),
        .measured_command => matchesShape(&measured_command_fields, view, ty),
        .ssh_sessions => view.desc(ty) == .list and isSshResult(view, view.desc(ty).list),
        .ssh_info => matchesShape(&ssh_info_fields, view, ty),
        .ssh_exec => matchesShape(&ssh_exec_fields, view, ty),
        .ssh_certainty => view.desc(ty) == .enumeration and host_ssh.isCertainty(view.desc(ty).enumeration.module, view.desc(ty).enumeration.name),
        .uname => matchesShape(&uname_fields, view, ty),
        .path_limits => matchesShape(&path_limits_fields, view, ty),
        .copy_tree => matchesShape(&copy_tree_fields, view, ty),
        .removed_manifest => matchesShape(&removed_manifest_fields, view, ty),
        .file_identity => matchesShape(&file_identity_fields, view, ty),
        .statvfs => matchesShape(&statvfs_fields, view, ty),
        .filesystem_stats => matchesShape(&filesystem_stats_fields, view, ty),
        .copy_file => matchesCopyFile(view, ty),
        .temp_file => matchesShape(&temp_file_fields, view, ty),
        .mount => matchesShape(&mount_fields, view, ty),
        .mounts => view.desc(ty) == .stream and matchesShape(&mount_fields, view, view.desc(ty).stream),
        .data_ranges => view.desc(ty) == .list and matchesShape(&data_range_fields, view, view.desc(ty).list),
        .calendar => matchesShape(&calendar_fields, view, ty),
        .bytes_comparison => matchesShape(&bytes_comparison_fields, view, ty),
        .bytes_copy => matchesShape(&bytes_copy_fields, view, ty),
        .hash_checksum => matchesShape(&hash_checksum_fields, view, ty),
        .checksum_line => matchesShape(&checksum_line_fields, view, ty),
        .stat => matchesShape(&stat_fields, view, ty),
        .regular_file => matchesShape(&regular_fields, view, ty),
        .root_children => matchesShape(&root_children_fields, view, ty),
        .root_filesystem_stats => matchesShape(&root_filesystem_fields, view, ty),
        .metadata => fs_root_contract.matchesRecord(fs_root_contract.MetadataField, view, ty),
        .fd_status => matchesShape(&fd_status_fields, view, ty),
        .tty_attrs => matchesShape(&tty_attrs_fields, view, ty),
        .env_entries => view.desc(ty) == .list and matchesShape(&env_entry_fields, view, view.desc(ty).list),
        .str_list => view.desc(ty) == .list and view.desc(ty).list == .str,
        .bytes_list => view.desc(ty) == .list and view.desc(ty).list == .bytes,
        .byte_stream => view.desc(ty) == .stream and view.desc(ty).stream == .bytes,
        .path_list => view.desc(ty) == .list and view.desc(ty).list == .path,
        .regex_matches => view.desc(ty) == .list and matchesShape(&regex_match_fields, view, view.desc(ty).list),
        .regex_found => view.desc(ty) == .list and matchesShape(&regex_found_fields, view, view.desc(ty).list),
        .regex_captures => view.desc(ty) == .list and view.isOptional(view.desc(ty).list) and matchesShape(&regex_match_fields, view, view.present(view.desc(ty).list)),
        .directory_entries => view.desc(ty) == .stream and fs_root_contract.matchesRecord(fs_root_contract.MetadataField, view, view.desc(ty).stream),
        .dns_records => view.desc(ty) == .list and matchesShape(&dns_record_fields, view, view.desc(ty).list),
        .dns_hosts => view.desc(ty) == .list and matchesShape(&dns_host_fields, view, view.desc(ty).list),
        .optional_status => view.isOptional(ty) and view.present(ty) == .process_status,
        .optional_path => view.isOptional(ty) and view.present(ty) == .path,
        .optional_str => view.isOptional(ty) and view.present(ty) == .str,
        .optional_int => view.isOptional(ty) and view.present(ty) == .int,
        .optional_bytes => view.isOptional(ty) and view.present(ty) == .bytes,
        .archive_entries => view.desc(ty) == .stream and archive_list.matchesEntry(view, view.desc(ty).stream),
        .net_response => host_http.matchesResponse(view, ty, true),
        .net_transfer => host_http.matchesResponse(view, ty, false),
        .net_responses => isResponseResults(view, ty, true),
        .net_transfers => isResponseResults(view, ty, false),
        .net_pool => matchesShape(&net_pool_fields, view, ty),
        .test_calls => view.desc(ty) == .list and matchesShape(&test_call_fields, view, view.desc(ty).list),
        .user_record => matchesShape(&user_record_fields, view, ty),
        .group_record => matchesShape(&group_record_fields, view, ty),
        .unix_id => matchesShape(&unix_id_fields, view, ty),
        .int_list => view.desc(ty) == .list and view.desc(ty).list == .int,
        .linux_file_attrs => matchesShape(&linux_file_attrs_fields, view, ty),
        .linux_partition_table => matchesShape(&linux_partition_table_fields, view, ty),
        .linux_semaphore_element => matchesShape(&linux_semaphore_element_fields, view, ty),
        .linux_sample => matchesShape(&linux_sample_fields, view, ty),
        .linux_namespaces => view.desc(ty) == .list and matchesShape(&linux_namespace_fields, view, view.desc(ty).list),
        .udp_received => matchesShape(&udp_received_fields, view, ty),
        .net_headers => view.desc(ty) == .list and matchesShape(&net_header_fields, view, view.desc(ty).list),
        .net_ready => matchesShape(&net_ready_fields, view, ty),
        .net_request_head => view.isOptional(ty) and matchesShape(&net_request_head_fields, view, view.present(ty)),
        .linux_received_message => matchesShape(&linux_received_message_fields, view, ty),
        .linux_netlink_messages => view.desc(ty) == .list and matchesShape(&linux_netlink_message_fields, view, view.desc(ty).list),
        .linux_netlink_ack => matchesShape(&linux_netlink_ack_fields, view, ty),
        .linux_network_dump => matchesShape(&linux_network_dump_fields, view, ty),
        .uint => ty == .uint,
        .linux_sg_io => matchesShape(&linux_sg_io_fields, view, ty),
        .linux_ata_result => matchesShape(&linux_ata_result_fields, view, ty),
        .linux_ata_smart_status => matchesShape(&linux_ata_smart_status_fields, view, ty),
        .linux_nvme_command => matchesShape(&linux_nvme_command_fields, view, ty),
        .linux_block_signatures => view.desc(ty) == .list and matchesShape(&linux_block_signatures_fields, view, view.desc(ty).list),
        .linux_blockdev_info => matchesShape(&linux_blockdev_info_fields, view, ty),
        .linux_uevent_stream => view.desc(ty) == .stream and matchesShape(&linux_uevent_stream_fields, view, view.desc(ty).stream),
        .linux_block_devices => view.desc(ty) == .stream and matchesShape(&linux_block_devices_fields, view, view.desc(ty).stream),
        .linux_rfkill_list => view.desc(ty) == .stream and matchesShape(&linux_rfkill_list_fields, view, view.desc(ty).stream),
        .linux_loop_list => view.desc(ty) == .stream and matchesShape(&linux_loop_list_fields, view, view.desc(ty).stream),
        .linux_blkid => matchesShape(&linux_blkid_fields, view, ty),
        .linux_fsck => matchesShape(&linux_fsck_fields, view, ty),
        .linux_storage_candidates => view.desc(ty) == .list and matchesShape(&linux_storage_candidate_fields, view, view.desc(ty).list),
        .linux_privileges => matchesShape(&linux_privileges_fields, view, ty),
        .linux_open_files => view.desc(ty) == .stream and matchesShape(&linux_open_file_fields, view, view.desc(ty).stream),
        .linux_net_constants => matchesShape(&linux_net_constant_fields, view, ty),
        .linux_socket_address => matchesShape(&linux_socket_address_fields, view, ty),
        .linux_accepted_socket => matchesShape(&linux_accepted_socket_fields, view, ty),
        .system_memory => matchesShape(&system_memory_fields, view, ty),
        .system_os_release => matchesShape(&system_os_release_fields, view, ty),
        .system_execution_units => matchesShape(&system_execution_units_fields, view, ty),
        .signals => view.desc(ty) == .list and matchesShape(&signal_fields, view, view.desc(ty).list),
        .locale_numeric => matchesShape(&locale_numeric_fields, view, ty),
        .locale_time => matchesShape(&locale_time_fields, view, ty),
        .long_double_parsed => matchesShape(&long_double_parsed_fields, view, ty),
        .long_double_formatted => matchesShape(&long_double_formatted_fields, view, ty),
        .rlimit => matchesShape(&rlimit_fields, view, ty),
        .rlimits => view.desc(ty) == .list and matchesShape(&rlimit_fields, view, view.desc(ty).list),
        .process_spawned => matchesShape(&process_spawned_fields, view, ty),
        .process_list => view.desc(ty) == .stream and matchesShape(&process_entry_fields, view, view.desc(ty).stream),
        .process_threads => view.desc(ty) == .stream and matchesShape(&process_thread_fields, view, view.desc(ty).stream),
        .process_stats => matchesShape(&process_stats_fields, view, ty),
        .process_ports => view.desc(ty) == .stream and matchesShape(&process_port_fields, view, view.desc(ty).stream),
        .process_scheduler => matchesShape(&process_scheduler_fields, view, ty),
        .process_scheduler_range => matchesShape(&process_scheduler_range_fields, view, ty),
        .process_io_priority => matchesShape(&process_io_priority_fields, view, ty),
        .env_list => view.desc(ty) == .list and matchesShape(&env_text_entry_fields, view, view.desc(ty).list),
        .env_path_entries => view.desc(ty) == .list and matchesShape(&env_path_entry_fields, view, view.desc(ty).list),
        .cli_tokens => view.desc(ty) == .list and matchesShape(&cli_token_fields, view, view.desc(ty).list),
        .linux_meminfo => matchesShape(&linux_memory_sample_fields, view, ty),
        .linux_modules => view.desc(ty) == .stream and matchesShape(&linux_module_fields, view, view.desc(ty).stream),
        .linux_dmesg => view.desc(ty) == .stream and view.desc(ty).stream == .str,
        .linux_disk_usage => view.desc(ty) == .stream and matchesShape(&linux_disk_usage_fields, view, view.desc(ty).stream),
        .linux_modinfo => matchesShape(&linux_modinfo_fields, view, ty),
        .linux_module_plan => view.desc(ty) == .list and matchesShape(&linux_module_plan_fields, view, view.desc(ty).list),
        .unix_load_average => matchesShape(&unix_load_average_fields, view, ty),
        .unix_utmp_records => view.desc(ty) == .list and matchesShape(&unix_utmp_fields, view, view.desc(ty).list),
        .poll_entries => view.desc(ty) == .list and matchesShape(&poll_fields, view, view.desc(ty).list),
        .unix_child => matchesShape(&unix_child_fields, view, ty),
        .unix_logged => matchesShape(&unix_logged_fields, view, ty),
        .unix_child_events => view.desc(ty) == .stream and matchesShape(&unix_child_event_fields, view, view.desc(ty).stream),
        .unix_pid1_event => matchesShape(&unix_pid1_event_fields, view, ty),
        .unix_pid1_shutdown => matchesShape(&unix_pid1_shutdown_fields, view, ty),
        .child_usage => matchesShape(&child_usage_fields, view, ty),
        .unix_kill_all => matchesShape(&unix_kill_all_fields, view, ty),
        .unix_pty => matchesShape(&unix_pty_fields, view, ty),
        .unix_window_size => matchesShape(&unix_window_size_fields, view, ty),
        .unix_tty_table => matchesShape(&unix_tty_table_fields, view, ty),
        .any => ty == .any,
        .elf_info => matchesShape(&elf_info_fields, view, ty),
        .mime_info => view.isOptional(ty) and host_mime.matchesInfo(view, view.present(ty)),
        .mime_parse => host_mime.matchesParse(view, ty),
        .yaml_documents, .yaml_source_documents => view.desc(ty) == .list and view.desc(view.item(ty)) == .list and
            matchesShape(if (output == .yaml_documents) &yaml_node_fields else &yaml_source_fields, view, view.item(view.item(ty))),
        .diff_result => matchesShape(&diff_result_fields, view, ty),
        .patch_result => matchesShape(&patch_result_fields, view, ty),
        .record => ty == .erased_record,
        .codec_sequence => blk: {
            const stream = view.desc(ty);
            if (stream != .stream) break :blk false;
            const item = view.desc(stream.stream);
            break :blk item == .typed_result and item.typed_result.item == .any and codec_sequence.isErrorFamily(view, item.typed_result.failure);
        },
        .codec_formats => view.desc(ty) == .list and matchesShape(&codec_format_fields, view, view.desc(ty).list),
        .syntax_snapshot => matchesShape(&syntax_snapshot_fields, view, ty),
    };
}

/// Whether `ty` is `Result[SshSession, SshError]`.
pub fn isSshResult(view: types.RuntimeView, ty: types.Type) bool {
    const desc = view.desc(ty);
    return desc == .typed_result and desc.typed_result.item == .ssh_session and isSshError(view, desc.typed_result.failure);
}

pub fn isSshError(view: anytype, ty: types.Type) bool {
    const desc = view.desc(ty);
    return desc == .error_family and host_ssh.isFamily(desc.error_family);
}

pub fn removedFsFunction(name: []const u8) bool {
    for ([_][]const u8{ "chmod", "copy", "executable", "exists", "metadata", "mkdir", "read_text", "remove", "rename", "write", "write_atomic" }) |removed| {
        if (std.mem.eql(u8, removed, name)) return true;
    }
    return false;
}

pub fn legacyFsRootMethod(name: []const u8) ?[]const u8 {
    return std.StaticStringMap([]const u8).initComptime(.{
        .{ "close_root", "close" },
        .{ "root_path", "host_path" },
        .{ "root", "open_root" },
        .{ "root_read", "read_bytes" },
        .{ "root_read_text", "read_text" },
        .{ "root_read_result", "read_result" },
        .{ "root_filesystem_stats", "filesystem_stats" },
        .{ "root_children", "children" },
        .{ "root_write", "write" },
        .{ "root_write_atomic", "write_atomic" },
        .{ "root_metadata", "metadata" },
        .{ "root_stat", "stat" },
        .{ "root_exists", "exists" },
        .{ "root_mkdir", "mkdir" },
        .{ "root_remove", "remove" },
        .{ "root_readlink", "readlink" },
        .{ "root_readlink_result", "readlink_result" },
        .{ "root_symlink", "symlink" },
        .{ "root_chmod", "chmod" },
        .{ "root_rename", "rename" },
        .{ "root_fsync", "fsync" },
    }).get(name);
}
