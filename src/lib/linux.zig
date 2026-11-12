//!
//! Simple Zig wrappers of Linux networking-related syscalls for
//! ease of use. More functions will be added as needed.
//!

const std = @import("std");
const l = std.os.linux;

pub const fd_t = l.fd_t;
pub const pid_t = l.pid_t;
pub const AF = l.AF;
pub const SOCK = l.SOCK;
pub const SOL = l.SOL;
pub const SO = l.SO;
pub const SA = l.SA;
pub const SIG = l.SIG;
pub const W = l.W;
pub const sockaddr = l.sockaddr;
pub const socklen_t = l.socklen_t;
pub const sigemptyset = l.sigemptyset;
pub const Sigaction = l.Sigaction;

pub fn waitpid(pid: i32, status: *i32, flags: u32) !pid_t {
    const rt = l.waitpid(pid, status, flags);
    return switch (l.errno(rt)) {
        .SUCCESS => @intCast(rt),
        .CHILD => error.ChildDoesNotExist,
        .INVAL => error.BadFlags,
        .SRCH => error.PidTooSmall,
        .AGAIN => error.WouldBlock,
        else => unreachable,
    };
}

pub fn sigaction(sig: SIG, noalias act: ?*const Sigaction, noalias oact: ?*Sigaction) !void {
    const rc = l.sigaction(sig, act, oact);
    return switch (l.errno(rc)) {
        .SUCCESS => {},
        .FAULT => error.SigactionBadMemory,
        .INVAL => error.SigactionBadSignal,
        else => unreachable,
    };
}

pub fn exit(status: i32) noreturn {
    l.exit(status);
}

pub fn fork() error{ForkFailed}!usize {
    const rt = l.fork();
    if (l.errno(rt) != .SUCCESS) return error.ForkFailed;
    return rt;
}

pub fn close(fd: fd_t) void {
    _ = l.close(fd);
}

pub fn socket(domain: u32, socket_type: u32, protocol: u32) error{SocketFailed}!fd_t {
    const rt = l.socket(domain, socket_type, protocol);
    if (l.errno(rt) != .SUCCESS) {
        return error.SocketFailed;
    }
    return @intCast(rt);
}

pub fn setsockopt(fd: fd_t, level: i32, optname: u32, optval: [*]const u8, optlen: socklen_t) !void {
    const rt = l.setsockopt(fd, level, optname, optval, optlen);
    if (l.errno(rt) != .SUCCESS) {
        return error.SetsockoptFailed;
    }
}

pub fn bind(fd: fd_t, addr: *const sockaddr.in) error{BindFailed}!void {
    const rt = l.bind(fd, @ptrCast(addr), @sizeOf(l.sockaddr.in));
    if (l.errno(rt) != .SUCCESS) {
        return error.BindFailed;
    }
}

pub fn listen(fd: fd_t, backlog: u32) error{ListenFailed}!void {
    const rt = l.listen(fd, backlog);
    if (l.errno(rt) != .SUCCESS) {
        return error.ListenFailed;
    }
}

pub const AcceptError = error{
    WouldBlock,
    FdIsClosed,
    ConnectionAborted,
    /// addr argument is not in a writable part
    /// of the user address space
    BadMemory,
    /// Interrupted by a signal that was caught
    /// before a valid connection arrived
    InterrupedBySignal,
    /// Either socket is not listening and SOCK_STREAM,
    /// and/or addrlen is invalid
    BadSocketOrAddress,
    /// Too many open file descriptors.
    FdQuotaExceeded,
    OutOfMemory,
    PermissionDenied,
    UnknownError,
};

pub fn accept(fd: fd_t, noalias addr: ?*sockaddr, noalias len: ?*socklen_t) AcceptError!fd_t {
    const rc = l.accept(fd, addr, len);
    return switch (l.errno(rc)) {
        .SUCCESS => @intCast(rc),
        .AGAIN => error.WouldBlock,
        .BADF => error.FdIsClosed,
        .CONNABORTED => error.ConnectionAborted,
        .FAULT => error.BadMemory,
        .INTR => error.InterrupedBySignal,
        .INVAL, .OPNOTSUPP, .PROTO, .NOTSOCK => error.BadSocketOrAddress,
        .MFILE, .NFILE => error.FdQuotaExceeded,
        .NOBUFS, .NOMEM => error.OutOfMemory,
        .PERM => error.PermissionDenied,
        else => error.UnknownError,
    };
}

pub fn read(fd: fd_t, buf: []u8) error{ ReadFailed, EndOfStream }!usize {
    const rt = l.read(fd, buf.ptr, buf.len);
    return switch (l.errno(rt)) {
        .SUCCESS => if (rt == 0) error.EndOfStream else rt,
        else => error.ReadFailed,
    };
}

pub fn writeAll(fd: fd_t, bytes: []const u8) error{WriteFailed}!void {
    var i: usize = 0;
    var rt: usize = 0;
    while (i != bytes.len) : (i += rt) {
        rt = l.write(fd, bytes[i..].ptr, bytes[i..].len);
        if (l.errno(rt) != .SUCCESS) return error.WriteFailed;
    }
}
