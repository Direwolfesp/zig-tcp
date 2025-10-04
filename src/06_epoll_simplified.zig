const std = @import("std");
const net = std.net;
const posix = std.posix;
const linux = std.os.linux;

// Added this simple client
const Client = struct {
    socket: posix.socket_t,
};

pub fn main() !void {
    // We now need an allocator,
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const allocator = gpa.allocator();

    const address = try std.net.Address.parseIp("0.0.0.0", 5882);

    const tpe: u32 = posix.SOCK.STREAM | posix.SOCK.NONBLOCK;
    const protocol = posix.IPPROTO.TCP;
    const listener = try posix.socket(address.any.family, tpe, protocol);
    defer posix.close(listener);

    try posix.setsockopt(listener, posix.SOL.SOCKET, posix.SO.REUSEADDR, &std.mem.toBytes(@as(c_int, 1)));
    try posix.bind(listener, &address.any, address.getOsSockLen());
    try posix.listen(listener, 128);

    const efd = try posix.epoll_create1(0);

    {
        // monitor our listening socket
        var event = linux.epoll_event{ .events = linux.EPOLL.IN, .data = .{ .ptr = 0 } };
        try posix.epoll_ctl(efd, linux.EPOLL.CTL_ADD, listener, &event);
    }

    var ready_list: [128]linux.epoll_event = undefined;
    while (true) {
        const ready_count = posix.epoll_wait(efd, &ready_list, -1);
        for (ready_list[0..ready_count]) |ready| {
            // we're using ptr instead of fd
            switch (ready.data.ptr) {
                0 => {
                    const socket = try posix.accept(listener, null, null, posix.SOCK.NONBLOCK);
                    errdefer posix.close(socket);

                    // We create a client
                    const client = try allocator.create(Client);
                    errdefer allocator.destroy(client);
                    client.* = .{ .socket = socket };

                    var event = linux.epoll_event{
                        .events = linux.EPOLL.IN,
                        // instead of setting fd, we set ptr which is a usize
                        .data = .{ .ptr = @intFromPtr(client) },
                    };

                    try posix.epoll_ctl(efd, linux.EPOLL.CTL_ADD, socket, &event);
                },
                else => |nptr| {
                    var closed = false;
                    var buf: [4096]u8 = undefined;

                    // we can get the client from data.ptr by reversing
                    // @intFromPtr with a call to @ptrFromInt
                    const client: *Client = @ptrFromInt(nptr);

                    // We should use client.readMessage() when we add our Reader
                    // back into our Client.
                    const read = posix.read(client.socket, &buf) catch 0;
                    if (read == 0) {
                        closed = true;
                    } else {
                        std.debug.print("[{d}] got: {any}\n", .{ client.socket, buf[0..read] });
                    }

                    if (closed or ready.events & linux.EPOLL.RDHUP == linux.EPOLL.RDHUP) {
                        posix.close(client.socket);
                        allocator.destroy(client);
                    }
                },
            }
        }
    }
}
