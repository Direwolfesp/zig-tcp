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
//! - Optimized writing: using `posix.writev()` insted to write data from multiple buffers (Vectored I/O)
//! - Optimized reading: creating a `Reader` struct that has its own buffer and manages it
//! - Created a Client class that handles its own connection
//! - Added a Thread.Pool to have a simultaneous number of connections.

// if set to 0, the OS will pick one for us
const PORT: u16 = 5882;

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const allocator = gpa.allocator();

    var pool: std.Thread.Pool = undefined;
    try std.Thread.Pool.init(&pool, .{ .allocator = allocator, .n_jobs = 64 });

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

    while (true) {
        var client_addr: net.Address = undefined;
        var client_addr_len: posix.socklen_t = @sizeOf(net.Address);

        // blocking
        const socket = posix.accept(listener, &client_addr.any, &client_addr_len, 0) catch |err| {
            // rare but could happen
            std.debug.print("error accept: {}\n", .{err});
            continue;
        };

        const client = Client{ .socket = socket, .address = client_addr };
        // Thread pool implementation
        try pool.spawn(Client.handle, .{client});
        // Normal thread implementation
        // const thread = try std.Thread.spawn(.{}, Client.handle, .{client}); // if we passed a reference (&client), it will be UB
        // thread.detach(); // dont block on join(), this allow us to spawn more threads and keep looping
    }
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

/// Reader struct that handles reading messages from a socket
/// int a buffer (not-owned).
/// Follows the convention of a 4byte header len prefix
pub const Reader = struct {
    socket: posix.socket_t = undefined,
    buf: []u8 = undefined,
    /// is where in the buf that we're read up to, any next reads
    /// need to start from here
    pos: usize = 0,
    /// where the next message starts (the header included)
    start: usize = 0,

    fn readMessage(self: *Reader) anyerror![]u8 {
        // until we've read a message, or connection closed
        while (true) {
            // check if there is already a msg in the buf
            if (try self.bufferedMessage()) |msg| {
                return msg;
            }

            // read more data at self.pos to self.buf
            const n = try posix.read(self.socket, self.buf[self.pos..]);
            if (n == 0) {
                return error.Closed;
            }
            self.pos += n;
        }
    }

    /// Checks if theres a full message in `buf` already.
    /// If there isnt, check that we have enought space in `buf`
    /// for the next message.
    fn bufferedMessage(self: *Reader) error{BufferTooSmall}!?[]u8 {
        std.debug.assert(self.pos >= self.start);

        const unprocessed = self.buf[self.start..self.pos];

        if (unprocessed.len < 4) {
            // we need to account for the lenght prefix
            self.ensureSpace(4 - unprocessed.len) catch unreachable;
            return null;
        }

        const message_len: u32 = std.mem.readInt(u32, unprocessed[0..4], .little);
        const total_len: u32 = message_len + 4; // including the header itself

        if (unprocessed.len < total_len) {
            // make sure its safe to read the whole message
            try self.ensureSpace(total_len);
            return null;
        }

        self.start += total_len;
        return unprocessed[4..total_len];
    }

    /// Could mean two things:
    /// 1 - If the space is larger than the buffer, return error.
    /// 2 - If the space fits in buffer but there isnt enough free
    ///     space left (`self.buf.len` - `self.start`), move (compact) any unprocessed data
    ///     we have back to start.
    fn ensureSpace(self: *Reader, space: usize) error{BufferTooSmall}!void {
        if (self.buf.len < space) {
            // Even if we compacted the buf (moving away unprocessed data back to start),
            // we wouldn have enought space for this.
            return error.BufferTooSmall;
        }

        if (self.buf.len - self.start >= space) {
            // we have enough space
            return;
        }

        // compact unprocessed data back
        const unprocessed = self.buf[self.start..self.pos];
        std.mem.copyForwards(u8, self.buf[0..unprocessed.len], unprocessed);
        self.start = 0;
        self.pos = unprocessed.len;
    }
};

pub const Client = struct {
    socket: posix.socket_t = undefined,
    address: net.Address = undefined,

    pub fn init(socket: posix.socket_t, address: net.Address) Client {
        return .{
            .socket = socket,
            .address = address,
        };
    }

    pub fn handle(self: Client) void {
        self._handle() catch |err| switch (err) {
            error.Closed => {},
            error.WouldBlock => {},
            else => std.debug.print(
                "[{}] Client handle error: {}\n",
                .{ self.address, err },
            ),
        };
    }

    fn _handle(self: Client) !void {
        defer posix.close(self.socket);

        std.debug.print("[{}] connected\n", .{self.address});

        // again, we use setsockopt, now to set a receive/send timeouts of 2.5sec
        const timeout = posix.timeval{ .sec = 2, .usec = 500_000 };
        try posix.setsockopt(self.socket, posix.SOL.SOCKET, posix.SO.RCVTIMEO, &std.mem.toBytes(timeout));
        try posix.setsockopt(self.socket, posix.SOL.SOCKET, posix.SO.SNDTIMEO, &std.mem.toBytes(timeout));

        var buff: [1024]u8 = undefined;
        var reader = Reader{ .socket = self.socket, .buf = &buff };

        while (true) {
            const msg = try reader.readMessage();
            std.debug.print("[{}] Got {s}\n", .{ self.address, msg });
        }
    }
};

const std = @import("std");
const net = std.net;
const posix = std.posix;
