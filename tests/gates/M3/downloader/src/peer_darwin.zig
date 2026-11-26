//! Apple Silicon and Intel macOS put an EMS-capable OpenSSL outside PATH;
//! the system openssl is LibreSSL and does not negotiate RFC 7627 EMS.
pub const candidates = [_][]const u8{
    "/opt/homebrew/bin/openssl",
    "/usr/local/bin/openssl",
    "openssl",
};
