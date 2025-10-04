//! SUMMARY:
//! - create a listening socket (protocol, address family)
//! - `setsockopt()` to enable reuse address to avoid `TIME_WAIT` state for this ip:port combination
//! - bind listening socket to the address (socket, addr, addrlen)
//! - enable listening to upcoming requests (socket, backlog). Backlog limits the queue of incoming connections
//! - block on `accept(socket, client_addr, client_addr_len)` and wait for peer connections
//! - `setsockopt()` to enable read timeouts (`RCVTIMEO`) of 2.5sec on the peer socket
//! - block on `read(peer_socket, &buf)` and store message in buffer
//! - `write(peer_socket, msg)` the buffer back to the peer (echo)
//! - INFO: `posix.write()` is only really writing to a kernel buffer so in normal cases, it isnt likely to
//!   stall. That said, there is a limit of how much data the OS can buffer. If you're writing data faster
//!   than the other end can process, `posix.write()` will block.
//!   In fact, we can use again `setsockopt()` to alter the buffer size (`SNDBUFF`).
//! - Use `setsockopt()` to enable write timeouts (`SNDTIMEO`) of 2.5sec to the peer
//! - INFO: the copies from the kernel in `posix.write()` can incur a big cost if we
//!   are streaming gigabytes of data. But if it didnt make a copy, how could we know
//!   when its safe to reuse/free the buffer?. Hint: iouring.

// if set to 0, the OS will pick one for us
const PORT: u16 = 5882;

pub fn main() !void {
    const addr = try net.Address.parseIp("127.0.0.1", PORT);

    const tpe: u32 = posix.SOCK.STREAM;
    const protocol: u32 = posix.IPPROTO.TCP;
    const listener: posix.socket_t = try posix.socket(addr.any.family, tpe, protocol);
    defer posix.close(listener);

    // set REUSEADDR=1 to avoid TIME_WAIT state for this ip:port combination
    try posix.setsockopt(
        listener,
        posix.SOL.SOCKET,
        posix.SO.REUSEADDR,
        &std.mem.toBytes(@as(c_int, 1)),
    );

    // configure socket as server
    try posix.bind(listener, &addr.any, addr.getOsSockLen());
    try posix.listen(listener, 128);
    std.debug.print("listening on {}\n", .{addr});

    var buf: [128]u8 = undefined;
    while (true) {
        var client_addr: net.Address = undefined;
        var client_addr_len: posix.socklen_t = @sizeOf(net.Address);

        // blocking
        const socket = posix.accept(listener, &client_addr.any, &client_addr_len, 0) catch |err| {
            // rare but could happen
            std.debug.print("error accept: {}\n", .{err});
            continue;
        };
        defer posix.close(socket);

        std.debug.print("{} connected\n", .{client_addr});

        // again, we use setsockopt, now to set a receive/send timeouts of 2.5sec
        const timeout = posix.timeval{ .sec = 2, .usec = 500_000 };
        try posix.setsockopt(socket, posix.SOL.SOCKET, posix.SO.RCVTIMEO, &std.mem.toBytes(timeout));
        try posix.setsockopt(socket, posix.SOL.SOCKET, posix.SO.SNDTIMEO, &std.mem.toBytes(timeout));

        // we could have used a thin zig wrapper around the socket fd, but whatever
        // const peer_stream = net.Stream{ .handle = socket };

        // blocking
        const read = posix.read(socket, &buf) catch |err| {
            std.debug.print("error reading: {}\n", .{err});
            continue;
        };

        // EOF
        if (read == 0)
            continue;

        writeAll(socket, buf[0..read]) catch |err| {
            // can easily happen if it disconnects
            std.debug.print("error writing: {}\n", .{err});
        };
    }
}

fn writeAll(socket: posix.socket_t, msg: []const u8) !void {
    // posix.write() should be thought as:
    // "the OS has made a copy of the data and is aware that it
    // needs to send it to the socket"
    // The OS and network device are all fairly free to
    // manage bytes as they see fit.
    var pos: usize = 0;
    while (pos < msg.len) {
        const written = try posix.write(socket, msg[pos..]);
        if (written == 0)
            return error.Closed;

        pos += written;
    }
}

// Uses a 4byte len prefix in little endian
fn writeMessage(socket: posix.socket_t, msg: []const u8) !void {
    var header: [4]u8 = undefined;
    std.mem.writeInt(u32, &header, @intCast(msg.len), .little);
    try writeAll(socket, header);
    try writeAll(socket, msg);
}

// Reads as much bytes as `buf.len`
fn readAll(socket: posix.socket_t, buf: []u8) !void {
    var into = buf;
    while (into.len > 0) {
        const n = try posix.read(socket, into);
        if (n == 0)
            return error.Closed;
        into = into[n..];
    }
}

// Reads messages based on 4bytes prefix len.
// Populates `buf` with the read message.
fn readMessage(socket: posix.socket_t, buf: []u8) ![]u8 {
    var header: [4]u8 = undefined;
    try readAll(socket, header);

    const len = std.mem.readInt(u32, &header, .little);
    if (len > buf.len)
        error.BufferTooSmall;

    const msg = buf[0..len];
    try readAll(socket, msg);
    return msg;
}

const std = @import("std");
const net = std.net;
const posix = std.posix;
