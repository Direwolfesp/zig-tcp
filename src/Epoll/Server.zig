const std = @import("std");
const Allocator = std.mem.Allocator;
const posix = std.posix;
const log = std.log;
const linux = std.os.linux;
const net = std.net;

const Epoll = @import("Epoll.zig");
const Client = @import("Client.zig");
const ClientList = Client.ClientList;
const ClientNode = Client.ClientNode;

const Server = @This();

/// 1 minute
const READ_TIMEOUT_MS = 1 * std.time.ms_per_min;

/// maximum # of allowed clients
max: usize,
loop: Epoll,
/// creates our polls and clients slices and is passed to Client.init
/// for it to create our read buffer.
allocator: Allocator,
/// The number of clients we currently have connected
connected: usize,
read_timeout_list: ClientList,
/// for creating client
client_pool: std.heap.MemoryPool(Client),
/// for creating nodes for our read_timeout list
client_node_pool: std.heap.MemoryPool(ClientList.Node),

pub fn init(allocator: Allocator, max: usize) !Server {
    const loop = try Epoll.init();
    errdefer loop.deinit();

    const clients = try allocator.alloc(*Client, max);
    errdefer allocator.free(clients);

    return .{
        .max = max,
        .loop = loop,
        .connected = 0,
        .allocator = allocator,
        .read_timeout_list = .{},
        .client_pool = std.heap.MemoryPool(Client).init(allocator),
        .client_node_pool = std.heap.MemoryPool(ClientNode).init(allocator),
    };
}

pub fn deinit(self: *Server) void {
    self.loop.deinit();
    self.client_pool.deinit();
    self.client_node_pool.deinit();
}

pub fn run(self: *Server, address: std.net.Address) !void {
    const tpe: u32 = posix.SOCK.STREAM | posix.SOCK.NONBLOCK;
    const protocol = posix.IPPROTO.TCP;
    const listener = try posix.socket(address.any.family, tpe, protocol);
    defer posix.close(listener);

    try posix.setsockopt(listener, posix.SOL.SOCKET, posix.SO.REUSEADDR, &std.mem.toBytes(@as(c_int, 1)));
    try posix.bind(listener, &address.any, address.getOsSockLen());
    try posix.listen(listener, 128);
    std.debug.print("Listening on {}\n", .{address});
    var read_timeout_list = &self.read_timeout_list;

    try self.loop.addListener(listener);

    while (true) {
        const next_timeout = self.enforceTimeout();
        const ready_events = self.loop.wait(next_timeout);
        for (ready_events) |ready| {
            switch (ready.data.ptr) {
                0 => self.accept(listener) catch |err| log.err("failed to accept: {}", .{err}),
                else => |nptr| {
                    const events = ready.events;
                    const client: *Client = @ptrFromInt(nptr);

                    if (events & linux.EPOLL.IN == linux.EPOLL.IN) {
                        // this socket is ready to be read
                        while (true) {
                            const msg = client.readMessage() catch {
                                self.closeClient(client);
                                break;
                            } orelse break; // no more messages

                            client.read_timeout = std.time.milliTimestamp() + READ_TIMEOUT_MS;
                            read_timeout_list.remove(client.read_timeout_node);
                            read_timeout_list.append(client.read_timeout_node);

                            client.writeMessage(msg) catch {
                                self.closeClient(client);
                                break;
                            };
                        }
                    } else if (events & linux.EPOLL.OUT == linux.EPOLL.OUT) {
                        client.write() catch self.closeClient(client);
                    }
                },
            }
        }
    }
}

pub fn enforceTimeout(self: *Server) i32 {
    const now = std.time.milliTimestamp();
    var node = self.read_timeout_list.first;
    while (node) |n| {
        const client = n.data;
        const diff = client.read_timeout - now;
        if (diff > 0) {
            // this client's timeout is the first one that's in the
            // future, so we now know the maximum time we can block on
            // poll before having to call enforceTimeout again
            return @intCast(diff);
        }

        // This client's timeout is in the past. Close the socket
        // Ideally, we'd call server.removeClient() and just remove the
        // client directly. But within this method, we don't know the
        // client_polls index. When we move to epoll / kqueue, this problem
        // will go away, since we won't need to maintain polls and client_polls
        // in sync by index.
        posix.shutdown(client.socket, .recv) catch {};
        node = n.next;
    } else {
        // We have no client that times out in the future (if we did
        // we would have hit the return above).
        return -1;
    }
}

pub fn accept(self: *Server, listener: posix.socket_t) !void {
    const space = self.max - self.connected;
    for (0..space) |_| {
        var address: net.Address = undefined;
        var address_len: posix.socklen_t = @sizeOf(net.Address);

        const socket = posix.accept(
            listener,
            &address.any,
            &address_len,
            posix.SOCK.NONBLOCK,
        ) catch |err| switch (err) {
            error.WouldBlock => return,
            else => return err,
        };

        const client = try self.client_pool.create();
        errdefer self.client_pool.destroy(client);
        client.* = Client.init(self.allocator, socket, address, &self.loop) catch |err| {
            posix.close(socket);
            log.err("failed to initialize client: {}", .{err});
            return;
        };
        errdefer client.deinit(self.allocator);

        client.read_timeout = std.time.milliTimestamp() + READ_TIMEOUT_MS;
        client.read_timeout_node = try self.client_node_pool.create();
        errdefer self.client_node_pool.destroy(client.read_timeout_node);

        client.read_timeout_node.* = .{
            .next = null,
            .prev = null,
            .data = client,
        };
        self.read_timeout_list.append(client.read_timeout_node);
        try self.loop.newClient(client);
        self.connected += 1;
    } else {
        // we've run out of space, stop monitoring the listening socket
        try self.loop.removeListener(listener);
    }
}

pub fn closeClient(self: *Server, client: *Client) void {
    self.read_timeout_list.remove(client.read_timeout_node);

    posix.close(client.socket);
    self.client_node_pool.destroy(client.read_timeout_node);
    client.deinit(self.allocator);
    self.client_pool.destroy(client);
}
