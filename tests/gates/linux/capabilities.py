#!/usr/bin/env python3
"""Report the host capabilities that determine native Linux qualification."""

import json
import os
import platform

libc_name, libc_version = platform.libc_ver()
stats = os.statvfs(".")

print(
    json.dumps(
        {
            "libc": libc_name or "musl",
            "libc_version": libc_version,
            "abi": platform.machine(),
            "kernel": platform.release(),
            "filesystem_block_bytes": stats.f_frsize,
            "filesystem_available_blocks": stats.f_bavail,
        },
        sort_keys=True,
    )
)
