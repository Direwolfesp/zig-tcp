const std = @import("std");
const linux = @import("linux");

pub fn main() !void {
    std.log.debug("Im the fork one", .{});
    const listener_fd: linux.fd_t = try linux.socket(linux.AF.INET, linux.SOCK.STREAM, 0);
    defer linux.close(listener_fd);

    // avoid error address already in use
    try linux.setsockopt(
        listener_fd,
        linux.SOL.SOCKET,
        linux.SO.REUSEADDR,
        &std.mem.toBytes(@as(c_int, 1)),
        @sizeOf(c_int),
    );

    var addr: linux.sockaddr.in = .{
        .addr = std.mem.readInt(u32, &[_]u8{ 127, 0, 0, 1 }, .little),
        .port = std.mem.nativeToBig(u16, 7777),
    };
    try linux.bind(listener_fd, &addr);
    try linux.listen(listener_fd, 128);
    std.log.debug("Listening on 127.0.0.1:7777", .{});

    while (true) {
        var client_addr_in: linux.sockaddr.in = undefined;
        var client_addr_in_len: linux.socklen_t = @sizeOf(@TypeOf(client_addr_in));
        const client = try linux.accept(listener_fd, @ptrCast(&client_addr_in), &client_addr_in_len);

        const pid = try linux.fork();
        if (pid == 0) {
            handleClient(client, &client_addr_in) catch |err| {
                std.log.err("client exited with error: {t}", .{err});
            };
            std.log.debug("connection closed", .{});
            linux.exit(0);
        } else {
            linux.close(client);
        }
    }
}

fn handleClient(socket: linux.fd_t, address: *const linux.sockaddr.in) !void {
    defer linux.close(socket);
    const client_address: std.Io.net.IpAddress = .{ .ip4 = .{
        .bytes = @bitCast(address.addr),
        .port = address.port,
    } };
    std.log.debug("new connection from {f}", .{client_address});

    var recv_buf: [2048]u8 = undefined;
    while (true) {
        const n = linux.read(socket, &recv_buf) catch |err| switch (err) {
            error.EndOfStream => break,
            else => |e| return e,
        };
        const to_write = recv_buf[0..n];
        std.log.debug("read: {q}", .{to_write});
        try linux.writeAll(socket, to_write);
    }
}
