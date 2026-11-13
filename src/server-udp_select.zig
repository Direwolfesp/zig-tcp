//! Currently blocked by issue https://codeberg.org/ziglang/translate-c/issues/61
//! on translate-c dependency
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const linux = @import("linux");

pub fn main(init: std.process.Init) !void {
    std.log.debug("Im the udp_select one", .{});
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
        .port = std.mem.nativeToBig(u16, 7777),
    };
    // bind socket
    try linux.bind(listener_fd, &addr);
    std.log.debug("Listening on 127.0.0.1:7777", .{});

    // associate monitored file descriptors for ease of use
    const monitored = [_]struct {
        fd: linux.fd_t,
        name: enum { server, stdin },
    }{
        .{ .fd = listener_fd, .name = .server },
        .{ .fd = linux.STDIN_FILENO, .name = .stdin },
    };

    var input_buffer: [256]u8 = undefined;
    var client_addr_in: linux.sockaddr.in = undefined;
    var client_addr_in_len: linux.socklen_t = @sizeOf(@TypeOf(client_addr_in));
    var set: linux.fd_set = std.mem.zeroes(linux.fd_set);

    outer: while (true) {
        defer _ = arena.reset(.retain_capacity);
        linux.FD_ZERO(&set);
        for (monitored) |file| linux.FD_SET(&set, file.fd);
        _ = try linux.select(listener_fd + 1, &set, null, null, null);

        for (monitored) |file| if (linux.FD_ISSET(file.fd, &set)) {
            const command = std.mem.trim(u8, cmd_raw: switch (file.name) {
                .server => {
                    const msg = linux.recvfrom(
                        file.fd,
                        &input_buffer,
                        0,
                        &client_addr_in,
                        &client_addr_in_len,
                    ) catch break :outer;
                    std.log.debug("{d} bytes from {f}", .{ msg.len, fmtAddress(&client_addr_in) });
                    break :cmd_raw msg;
                },
                .stdin => {
                    const n = linux.read(file.fd, &input_buffer) catch break :outer;
                    break :cmd_raw input_buffer[0..n];
                },
            }, &std.ascii.whitespace);

            const response = getResponse(io, arena.allocator(), command) orelse break :outer;

            switch (file.name) {
                .server => {
                    const n = try linux.sendto(file.fd, response, 0, &client_addr_in, client_addr_in_len);
                    std.log.debug("sent {} bytes", .{n});
                },
                .stdin => {
                    try linux.writeAll(linux.STDOUT_FILENO, response);
                    try linux.writeAll(linux.STDOUT_FILENO, "\n");
                },
            }
        };
    }
}

/// Returns the result of the given date command. Or null when a quit command is detected
pub fn getResponse(io: Io, arena: Allocator, input: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, input, "t")) {
        // calculate time
        const now: std.Io.Timestamp = .now(io, .real);
        var es = std.time.epoch.EpochSeconds{ .secs = @intCast(now.toSeconds()) };
        const day_seconds = es.getDaySeconds();

        // Time: HH:MM:SS
        return arena.print("{d:02}:{d:02}:{d:02}", .{
            day_seconds.getHoursIntoDay() + 1,
            day_seconds.getMinutesIntoHour(),
            day_seconds.getSecondsIntoMinute(),
        }) catch @panic("OOM");
    } else if (std.mem.eql(u8, input, "d")) {
        // calculate date
        const now = std.Io.Timestamp.now(io, .real);
        var es = std.time.epoch.EpochSeconds{ .secs = @intCast(now.toSeconds()) };
        const day = es.getEpochDay();
        const day_info = day.calculateYearDay();
        const month_info = day_info.calculateMonthDay();

        // Date: YYYY-MM-DD
        return arena.print("{d:04}-{d:02}-{d:02}", .{
            day_info.year,
            month_info.month.numeric(),
            month_info.day_index + 1,
        }) catch @panic("OOM");
    } else if (std.mem.eql(u8, input, "q")) {
        return null;
    } else {
        return arena.print("Command {?} not supported", .{
            if (input.len > 0) input[0] else null,
        }) catch @panic("OOM");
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
