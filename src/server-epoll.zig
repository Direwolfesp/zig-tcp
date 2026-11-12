const std = @import("std");
const linux = @import("linux");

pub fn main() !void {
    std.log.debug("Im the epoll one", .{});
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

    // initialize epoll instant
    var events: [128]linux.epoll_event = undefined;
    const epoll_fd = try linux.epoll_create();
    defer linux.close(epoll_fd);

    // register listener socket
    events[0] = .{
        .data = .{ .fd = listener_fd },
        .events = linux.EPOLL.IN,
    };
    try linux.epoll_ctl(epoll_fd, .add, listener_fd, &events[0]);

    var recv_buf: [2048]u8 = undefined;
    while (true) {
        const ready_events = try linux.epoll_wait(epoll_fd, &events, null);
        for (ready_events) |event| {
            if (event.data.fd == listener_fd) {
                var client_addr_in: linux.sockaddr.in = undefined;
                var client_addr_in_len: linux.socklen_t = @sizeOf(@TypeOf(client_addr_in));
                const client = try linux.accept(listener_fd, @ptrCast(&client_addr_in), &client_addr_in_len);
                var ev: linux.epoll_event = .{
                    .data = .{ .fd = client },
                    .events = linux.EPOLL.IN,
                };
                try linux.epoll_ctl(epoll_fd, .add, client, &ev);
                std.log.debug("Got a new client from: {f}", .{fmtAddress(&client_addr_in)});
            } else {
                const client = event.data.fd;
                const n = linux.read(client, &recv_buf) catch |err| switch (err) {
                    error.EndOfStream => {
                        try linux.epoll_ctl(epoll_fd, .delete, client, null);
                        linux.close(client);
                        std.log.debug("client disconnected", .{});
                        continue;
                    },
                    else => |e| return e,
                };
                const to_write = recv_buf[0..n];
                std.log.debug("read: {q}", .{to_write});
                try linux.writeAll(client, to_write);
            }
        }
    }
}

pub fn fmtAddress(addr: *const linux.sockaddr.in) std.Io.net.IpAddress {
    return .{
        .ip4 = .{
            .bytes = @bitCast(addr.addr),
            .port = addr.port,
        },
    };
}
