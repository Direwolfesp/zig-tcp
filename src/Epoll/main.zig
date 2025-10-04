const std = @import("std");
const net = std.net;
const posix = std.posix;
const linux = std.os.linux;
const Allocator = std.mem.Allocator;
const Server = @import("Server.zig");

const log = std.log.scoped(.tcp_demo);
const PORT = 5882;

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const allocator = gpa.allocator();

    var server = try Server.init(allocator, 4096);
    defer server.deinit();

    const address = try std.net.Address.parseIp("127.0.0.1", PORT);
    try server.run(address);
    std.debug.print("STOPPED\n", .{});
}
