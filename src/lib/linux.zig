//!
//! Simple Zig wrappers of Linux networking-related syscalls for
//! ease of use. More functions will be added as needed.
//!

const std = @import("std");
const c = @import("c"); // necessary for select(2)
const Io = std.Io;
const l = std.os.linux;

// re-export common symbols
pub const fd_t = l.fd_t;
pub const pid_t = l.pid_t;
pub const AF = l.AF;
pub const SOCK = l.SOCK;
pub const SOL = l.SOL;
pub const SO = l.SO;
pub const SA = l.SA;
pub const SIG = l.SIG;
pub const W = l.W;
pub const EPOLL = l.EPOLL;
pub const MSG = l.MSG;
pub const sockaddr = l.sockaddr;
pub const socklen_t = l.socklen_t;
pub const sigemptyset = l.sigemptyset;
pub const Sigaction = l.Sigaction;
pub const epoll_event = l.epoll_event;
pub const fd_set = c.fd_set;
pub const FD_ISSET = c.FD_ISSET;
pub const FD_SET = c.FD_SET;
pub const FD_ZERO = c.FD_ZERO;
pub const STDIN_FILENO = l.STDIN_FILENO;
pub const STDOUT_FILENO = l.STDOUT_FILENO;
pub const STDERR_FILENO = l.STDERR_FILENO;

pub const SelectError = error{
    BadFileDescriptor,
    InterrupedBySignal,
    BadArguments,
    OutOfMemory,
};

pub fn select(
    nfds: fd_t,
    noalias readfds: ?*fd_set,
    noalias writefds: ?*fd_set,
    noalias exceptfds: ?*fd_set,
    timeout: ?*c.struct_timeval,
) SelectError!usize {
    const rc = c.select(nfds, readfds, writefds, exceptfds, timeout);
    return switch (l.errno(rc)) {
        .SUCCESS => @intCast(rc),
        .BADF => error.BadFileDescriptor,
        .INTR => error.InterrupedBySignal,
        .INVAL => error.BadArguments,
        .NOMEM => error.OutOfMemory,
        else => |e| std.debug.panic("TODO: handle {t}", .{e}),
    };
}

pub const SendRecvError = error{
    WouldBlock,
    InterrupedBySignal,
    OutOfMemory,
    BadFileDescriptor,
    Closed,
};

pub fn recvfrom(
    fd: fd_t,
    buf: []u8,
    flags: u32,
    noalias addr: ?*sockaddr.in,
    addr_len: ?*u32,
) SendRecvError![]const u8 {
    const rc = l.recvfrom(fd, buf.ptr, buf.len, flags, @ptrCast(addr), addr_len);
    return switch (l.errno(rc)) {
        .SUCCESS => buf[0..rc],
        .AGAIN => error.WouldBlock,
        .INTR => error.InterrupedBySignal,
        .NOMEM => error.OutOfMemory,
        .BADF, .NOTSOCK, .INVAL => error.BadFileDescriptor,
        .CONNREFUSED => error.Closed,
        else => |e| std.debug.panic("TODO: handle {t}", .{e}),
    };
}

pub fn sendto(
    fd: fd_t,
    buf: []const u8,
    flags: u32,
    noalias addr: ?*sockaddr.in,
    addr_len: u32,
) SendRecvError!usize {
    const rc = l.sendto(fd, buf.ptr, buf.len, flags, @ptrCast(addr), addr_len);
    return switch (l.errno(rc)) {
        .SUCCESS => rc,
        .AGAIN => error.WouldBlock,
        .INTR => error.InterrupedBySignal,
        .NOMEM => error.OutOfMemory,
        .BADF, .NOTSOCK, .INVAL => error.BadFileDescriptor,
        .CONNREFUSED => error.Closed,
        else => |e| std.debug.panic("TODO: handle {t}", .{e}),
    };
}

pub const EpollCreateError = error{
    OutOfMemory,
    FdQuotaExceeded,
};

pub fn epoll_create() EpollCreateError!fd_t {
    const rc = l.epoll_create();
    return switch (l.errno(rc)) {
        .SUCCESS => @intCast(rc),
        .MFILE, .NFILE => error.FdQuotaExceeded,
        .NOMEM => error.OutOfMemory,
        else => unreachable,
    };
}

pub const EpollWaitError = error{
    BadFileDescriptor,
    BadEvents,
    InterrupedBySignal,
};

pub fn epoll_wait(
    epoll_fd: fd_t,
    events: []epoll_event,
    timeout: ?Io.Duration,
) EpollWaitError![]const epoll_event {
    const rc = l.epoll_wait(
        epoll_fd,
        events.ptr,
        @intCast(events.len),
        if (timeout) |t| @intCast(t.toMilliseconds()) else -1,
    );
    return switch (l.errno(rc)) {
        .SUCCESS => events[0..rc],
        .BADF, .INVAL => error.BadFileDescriptor,
        .FAULT => error.BadEvents,
        .INTR => error.InterrupedBySignal,
        else => unreachable,
    };
}

pub const EpollCtl = enum(u32) {
    add = l.EPOLL.CTL_ADD,
    modify = l.EPOLL.CTL_MOD,
    delete = l.EPOLL.CTL_DEL,
};

pub const EpollCtlError = error{
    BadFileDescriptor,
    /// When .add and the supplied fd is already registered
    AlreadyRegistered,
    /// When .modify or .delete and fd isn't being registered already
    FdNotRegistered,
    /// When .add and fd refers to other epoll instance.
    TooManyReferences,
    /// Memory or fd limit exceeded
    SystemResources,
};

pub fn epoll_ctl(epoll_fd: fd_t, op: EpollCtl, fd: fd_t, event: ?*epoll_event) !void {
    const rc = l.epoll_ctl(epoll_fd, @backingInt(op), fd, event);
    return switch (l.errno(rc)) {
        .SUCCESS => {},
        .BADF, .INVAL, .PERM => error.BadFileDescriptor,
        .EXIST => error.AlreadyRegistered,
        .NOENT => error.FdNotRegistered,
        .LOOP => error.TooManyReferences,
        .NOMEM, .NOSPC => error.SystemResources,
        else => |e| @panic(@tagName(e)),
    };
}

pub const WaitError = error{
    ChildDoesNotExist,
    BadFlags,
    PidTooSmall,
    WouldBlock,
    UnknownError,
};

pub fn waitpid(pid: i32, status: *i32, flags: u32) WaitError!pid_t {
    const rt = l.waitpid(pid, status, flags);
    return switch (l.errno(rt)) {
        .SUCCESS => @intCast(rt),
        .CHILD => error.ChildDoesNotExist,
        .INVAL => error.BadFlags,
        .SRCH => error.PidTooSmall,
        .AGAIN => error.WouldBlock,
        else => error.UnknownError,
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

pub const ReadError = error{
    /// The other end has marked the fd as closed, or reached EOF.
    /// Usually not an error.
    EndOfStream,
    /// O_NONBLOCK was used and the read would block
    WouldBlock,
    /// fd refers to a directory
    IsDir,
    /// generic read error
    ReadFailed,
};

pub fn read(fd: fd_t, buf: []u8) ReadError!usize {
    const rt = l.read(fd, buf.ptr, buf.len);
    return switch (l.errno(rt)) {
        .SUCCESS => if (rt == 0) error.EndOfStream else rt,
        .AGAIN,
        => error.WouldBlock,
        .ISDIR => error.IsDir,
        else => error.ReadFailed,
    };
}

pub fn writeAll(fd: fd_t, bytes: []const u8) error{WriteFailed}!void {
    var i: usize = 0;
    var n: usize = 0;
    while (i != bytes.len) : (i += n) {
        n = l.write(fd, bytes[i..].ptr, bytes[i..].len);
        if (l.errno(n) != .SUCCESS) return error.WriteFailed;
    }
}
