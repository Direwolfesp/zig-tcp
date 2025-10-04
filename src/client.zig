//! Dummy client for testing connecting to the server.
//! Uses a 4 bytes little endian prefix to encode the message length
//! and uses vectored I/O.

const PORT: u16 = 5882;

pub fn main() !void {
    const address = try std.net.Address.parseIp("127.0.0.1", PORT);
    const tpe: u32 = posix.SOCK.STREAM;
    const protocol = posix.IPPROTO.TCP;

    const socket = try posix.socket(address.any.family, tpe, protocol);
    defer posix.close(socket);

    try posix.connect(socket, &address.any, address.getOsSockLen());
    try writeMessage(socket, "It's Over 9000!!");
}

fn writeAllVectored(socket: posix.socket_t, vec: []posix.iovec_const) !void {
    var i: usize = 0;
    while (true) {
        var n: usize = try posix.writev(socket, vec[i..]);
        while (n > vec[i].len) {
            n -= vec[i].len;
            i += 1;
            if (i >= vec.len)
                return;
        }
        vec[i].base += n;
        vec[i].len -= n;
    }
}

// Writes multiple buffers using Vectored I/O (https://en.wikipedia.org/wiki/Vectored_I/O)
fn writeMessage(socket: posix.socket_t, msg: []const u8) !void {
    var header: [4]u8 = undefined;
    std.mem.writeInt(u32, &header, @intCast(msg.len), .little);

    var vec = [2]posix.iovec_const{
        .{ .base = &header, .len = 4 },
        .{ .base = msg.ptr, .len = msg.len },
    };

    try writeAllVectored(socket, &vec);
}

const std = @import("std");
const net = std.net;
const posix = std.posix;
