//!
//! Simple Zig wrappers of Linux networking-related syscalls for
//! ease of use. More functions will be added as needed.
//!

const std = @import("std");
const l = std.os.linux;

pub const fd_t = l.fd_t;
pub const AF = l.AF;
pub const SOCK = l.SOCK;
pub const SOL = l.SOL;
pub const SO = l.SO;
pub const sockaddr = l.sockaddr;
pub const socklen_t = l.socklen_t;

pub fn exit(status: i32) noreturn {
    l.exit(status);
}

pub fn fork() error{ForkFailed}!usize {
    const rt = l.fork();
    if (l.errno(rt) != .SUCCESS) return error.ForkFailed;
    return rt;
}

pub fn close(fd: l.fd_t) void {
    _ = l.close(fd);
}

pub fn socket(domain: u32, socket_type: u32, protocol: u32) error{SocketFailed}!l.fd_t {
    const rt = l.socket(domain, socket_type, protocol);
    if (l.errno(rt) != .SUCCESS) {
        return error.SocketFailed;
    }
    return @intCast(rt);
}

pub fn setsockopt(fd: l.fd_t, level: i32, optname: u32, optval: [*]const u8, optlen: l.socklen_t) !void {
    const rt = l.setsockopt(fd, level, optname, optval, optlen);
    if (l.errno(rt) != .SUCCESS) {
        return error.SetsockoptFailed;
    }
}

pub fn bind(fd: l.fd_t, addr: *const l.sockaddr.in) error{BindFailed}!void {
    const rt = l.bind(fd, @ptrCast(addr), @sizeOf(l.sockaddr.in));
    if (l.errno(rt) != .SUCCESS) {
        return error.BindFailed;
    }
}

pub fn listen(fd: l.fd_t, backlog: u32) error{ListenFailed}!void {
    const rt = l.listen(fd, backlog);
    if (l.errno(rt) != .SUCCESS) {
        return error.ListenFailed;
    }
}

pub fn accept(fd: l.fd_t, noalias addr: ?*l.sockaddr, noalias len: ?*l.socklen_t) error{AcceptFailed}!l.fd_t {
    const rt = l.accept(fd, addr, len);
    if (l.errno(rt) != .SUCCESS) {
        return error.AcceptFailed;
    }
    return @intCast(rt);
}

pub fn read(fd: l.fd_t, buf: []u8) error{ ReadFailed, EndOfStream }!usize {
    const rt = l.read(fd, buf.ptr, buf.len);
    return switch (l.errno(rt)) {
        .SUCCESS => if (rt == 0) error.EndOfStream else rt,
        else => error.ReadFailed,
    };
}

pub fn writeAll(fd: l.fd_t, bytes: []const u8) error{WriteFailed}!void {
    var i: usize = 0;
    var rt: usize = 0;
    while (i != bytes.len) : (i += rt) {
        rt = l.write(fd, bytes[i..].ptr, bytes[i..].len);
        if (l.errno(rt) != .SUCCESS) return error.WriteFailed;
    }
}
