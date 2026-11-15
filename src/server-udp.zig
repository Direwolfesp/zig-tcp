const std = @import("std");
const linux = @import("linux");

const PORT = 7777;

pub fn main(init: std.process.Init) !void {
    std.log.debug("Im the udp one", .{});
    const io = init.io;
    const arena = init.arena;

    const listener_fd: linux.fd_t = try linux.socket(linux.AF.INET, linux.SOCK.DGRAM, 0);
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
        .port = std.mem.nativeToBig(u16, PORT),
    };
    try linux.bind(listener_fd, &addr);
    std.log.debug("Listening on 127.0.0.1:{d}", .{PORT});

    var recv_buf: [256]u8 = undefined;
    while (true) {
        defer _ = arena.reset(.retain_capacity);
        var client_addr_in: linux.sockaddr.in = undefined;
        var client_addr_in_len: linux.socklen_t = @sizeOf(@TypeOf(client_addr_in));
        const msg = try linux.recvfrom(listener_fd, &recv_buf, 0, &client_addr_in, &client_addr_in_len);
        std.log.debug("{d} bytes from {f}", .{ msg.len, fmtAddress(&client_addr_in) });
        const msg_trimmed = std.mem.trim(u8, msg, &std.ascii.whitespace);
        if (std.mem.eql(u8, msg_trimmed, "t")) {
            // calculate time
            const now: std.Io.Timestamp = .now(io, .real);
            var es = std.time.epoch.EpochSeconds{ .secs = @intCast(now.toSeconds()) };
            const day_seconds = es.getDaySeconds();

            // HH:MM:SS
            const time_fmt = try arena.allocator().print("{d:02}:{d:02}:{d:02}", .{
                day_seconds.getHoursIntoDay() + 1,
                day_seconds.getMinutesIntoHour(),
                day_seconds.getSecondsIntoMinute(),
            });
            const n = try linux.sendto(listener_fd, time_fmt, 0, &client_addr_in, client_addr_in_len);
            std.log.debug("sent {} bytes", .{n});
        } else if (std.mem.eql(u8, msg_trimmed, "d")) {
            // calculate date
            const now = std.Io.Timestamp.now(io, .real);
            var es = std.time.epoch.EpochSeconds{ .secs = @intCast(now.toSeconds()) };
            const day = es.getEpochDay();
            const day_info = day.calculateYearDay();
            const month_info = day_info.calculateMonthDay();

            // YYYY-MM-DD
            const date_fmt = try arena.allocator().print("{d:04}-{d:02}-{d:02}", .{
                day_info.year,
                month_info.month.numeric(),
                month_info.day_index + 1,
            });
            const n = try linux.sendto(listener_fd, date_fmt, 0, &client_addr_in, client_addr_in_len);
            std.log.debug("sent {} bytes", .{n});
        } else if (std.mem.eql(u8, msg_trimmed, "q")) {
            std.log.debug("Exiting...", .{});
            break;
        } else {
            std.log.debug("Command '{?c}' not supported", .{
                if (msg_trimmed.len > 0) msg_trimmed[0] else null,
            });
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
