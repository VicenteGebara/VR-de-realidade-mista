import CommonCrypto
import Foundation
#if canImport(zlib)
import zlib
#else
import Compression
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// What went wrong, in words for the person. Some troubles go away by themselves, others need something to be put right first.
struct RemoteTrouble: Error { let text: String; var passing = true }

/// The other computer's picture, as it arrives: 4 bytes a point, blue first, always solid.
final class Canvas: @unchecked Sendable {
    let width: Int, height: Int, stride: Int, base: UnsafeMutablePointer<UInt32>
    init(_ w: Int, _ h: Int) {
        width = w; height = h; stride = w * 4; base = .allocate(capacity: max(1, w * h)); base.initialize(repeating: 0xff00_0000, count: max(1, w * h))
    }
    deinit { base.deallocate() }
}

/// Undoes the compression of one stream that lasts as long as the connection.
final class Inflater {
    private struct Bad: Error {}
#if canImport(zlib)
    private let s = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    init() { s.initialize(to: z_stream()); inflateInit_(s, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) }
    deinit { inflateEnd(s); s.deallocate() }
    func reset() { inflateReset(s) }
    /// Fills `out` as far as the data goes and says how much came out.
    func run(_ input: UnsafeMutablePointer<UInt8>, _ n: Int, _ out: UnsafeMutablePointer<UInt8>, _ room: Int) throws -> Int {
        s.pointee.next_in = input; s.pointee.avail_in = UInt32(n); s.pointee.next_out = out; s.pointee.avail_out = UInt32(room)
        while s.pointee.avail_out > 0 {
            let r = inflate(s, Z_SYNC_FLUSH)
            if r == Z_BUF_ERROR || r == Z_STREAM_END { break }
            if r != Z_OK { throw Bad() }
            if s.pointee.avail_in == 0, s.pointee.avail_out > 0 { break }
        }
        let made = room - Int(s.pointee.avail_out)
        // The end mark of the block comes after the last point, and the stream needs it for what comes next.
        if s.pointee.avail_in > 0 { withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 64) { s.pointee.next_out = $0.baseAddress!; s.pointee.avail_out = 64; _ = inflate(s, Z_SYNC_FLUSH) } }
        return made
    }
#else
    private let s = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    private var skip = 2 // the two bytes in front that this library does not expect
    init() { compression_stream_init(s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) }
    deinit { compression_stream_destroy(s); s.deallocate() }
    func reset() { compression_stream_destroy(s); compression_stream_init(s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB); skip = 2 }
    func run(_ input: UnsafeMutablePointer<UInt8>, _ n: Int, _ out: UnsafeMutablePointer<UInt8>, _ room: Int) throws -> Int {
        let k = min(skip, n); skip -= k
        s.pointee.src_ptr = UnsafePointer(input + k); s.pointee.src_size = n - k; s.pointee.dst_ptr = out; s.pointee.dst_size = room
        while s.pointee.dst_size > 0 {
            let a = s.pointee.src_size, b = s.pointee.dst_size, r = compression_stream_process(s, 0)
            if r == COMPRESSION_STATUS_ERROR { throw Bad() }
            if r == COMPRESSION_STATUS_END || a == s.pointee.src_size && b == s.pointee.dst_size { break }
        }
        let made = room - s.pointee.dst_size
        if s.pointee.src_size > 0 { withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 64) { s.pointee.dst_ptr = $0.baseAddress!; s.pointee.dst_size = 64; _ = compression_stream_process(s, 0) } }
        return made
    }
#endif
}

/// Memory that grows when more is needed.
private final class Store {
    private(set) var p = UnsafeMutablePointer<UInt8>.allocate(capacity: 1 << 16), size = 1 << 16
    func atLeast(_ n: Int) -> UnsafeMutablePointer<UInt8> {
        if n > size { p.deallocate(); size = max(n, size * 2); p = .allocate(capacity: size) }
        return p
    }
    deinit { p.deallocate() }
}

/// The plain connection to the other computer.
final class Wire {
    private let fd: Int32, lock = NSLock(), queue = DispatchQueue(label: "oculos.remote")
    private var open = true
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1 << 17); private var from = 0, to = 0

    /// Takes an address or a name, with or without a port.
    init(_ address: String) throws {
        var host = address.trimmingCharacters(in: .whitespacesAndNewlines), port = "5900"
        if let i = host.lastIndex(of: ":"), let n = Int(host[host.index(after: i)...]) { port = String(n < 100 ? 5900 + n : n); host = String(host[..<i]) }
        guard !host.isEmpty else { throw RemoteTrouble(text: "Falta o endereço do computador.", passing: false) }
        var hints = addrinfo(); hints.ai_family = AF_INET
#if canImport(Darwin)
        hints.ai_socktype = SOCK_STREAM
#else
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
#endif
        var found: UnsafeMutablePointer<addrinfo>?
        // Windows answers to its name with .local after it.
        for h in host.contains(".") ? [host] : [host + ".local", host] where found == nil { if getaddrinfo(h, port, &hints, &found) != 0 { found = nil } }
        guard let a = found else { throw RemoteTrouble(text: "Não encontrei “\(host)” na rede. Confira o endereço.") }
        defer { freeaddrinfo(a) }
        let s = socket(a.pointee.ai_family, a.pointee.ai_socktype, a.pointee.ai_protocol)
        guard s >= 0 else { throw RemoteTrouble(text: "O iPad não abriu a conexão.") }
        let flags = fcntl(s, F_GETFL); _ = fcntl(s, F_SETFL, flags | O_NONBLOCK)
        var bad = connect(s, a.pointee.ai_addr, a.pointee.ai_addrlen) == 0 ? 0 : errno
        if bad == EINPROGRESS {
            var p = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
            if poll(&p, 1, 6000) > 0 { var e: Int32 = 0, n = socklen_t(4); getsockopt(s, SOL_SOCKET, SO_ERROR, &e, &n); bad = e } else { bad = ETIMEDOUT }
        }
        guard bad == 0 else {
            _ = close(s)
            throw RemoteTrouble(text: bad == ECONNREFUSED ? "O computador respondeu, mas o TightVNC Server não está ligado nele."
                : "O computador não respondeu. Veja se ele está ligado, no mesmo Wi-Fi, e se o Óculos pode usar a Rede Local nos Ajustes do iPad.")
        }
        _ = fcntl(s, F_SETFL, flags)
        var one: Int32 = 1; setsockopt(s, Int32(IPPROTO_TCP), TCP_NODELAY, &one, 4); setsockopt(s, SOL_SOCKET, SO_KEEPALIVE, &one, 4)
#if canImport(Darwin)
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
#endif
        fd = s; patience(10)
    }

    /// How long to wait for an answer. 0 waits for ever, because a computer where nothing moves says nothing.
    func patience(_ seconds: Int) { var t = timeval(); t.tv_sec = seconds; setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size)) }

    func read(_ n: Int, into out: UnsafeMutablePointer<UInt8>) throws {
        var done = 0
        while done < n {
            if from == to {
                let r = recv(fd, buffer, 1 << 17, 0)
                if r < 0, errno == EINTR { continue }
                guard r > 0 else { throw RemoteTrouble(text: "A conexão com o computador caiu.") }
                from = 0; to = r
            }
            let k = min(n - done, to - from); memcpy(out + done, buffer + from, k); from += k; done += k
        }
    }

    func bytes(_ n: Int) throws -> [UInt8] { var a = [UInt8](repeating: 0, count: n); if n > 0 { try a.withUnsafeMutableBufferPointer { try read(n, into: $0.baseAddress!) } }; return a }
    func u8() throws -> Int { var v: UInt8 = 0; try read(1, into: &v); return Int(v) }
    func u16() throws -> Int { let b = try bytes(2); return Int(b[0]) << 8 | Int(b[1]) }
    func u32() throws -> Int { let b = try bytes(4); return Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3]) }
    func skip(_ n: Int) throws { var left = n; while left > 0 { let k = min(left, 4096); _ = try bytes(k); left -= k } }

    /// Sends in order, without holding up whoever asks.
    func send(_ b: [UInt8]) {
        queue.async { [self] in
            var at = 0
            while at < b.count {
                lock.lock(); defer { lock.unlock() }
                guard open else { return }
#if canImport(Darwin)
                let r = b.withUnsafeBytes { Darwin.send(fd, $0.baseAddress! + at, b.count - at, 0) }
#else
                let r = b.withUnsafeBytes { Glibc.send(fd, $0.baseAddress! + at, b.count - at, Int32(MSG_NOSIGNAL)) }
#endif
                if r <= 0 { if errno == EINTR { continue }; return }
                at += r
            }
        }
    }

    /// Wakes up whoever is reading. The rest is cleared away with the object.
    func hangUp() { shutdown(fd, Int32(2)) }
    deinit { lock.lock(); open = false; lock.unlock(); _ = close(fd); buffer.deallocate() }
}

/// Speaks VNC (RFC 6143), which TightVNC on Windows, macOS and Linux understand. Runs on a thread of its own.
final class RemoteScreen: @unchecked Sendable {
    /// Draws a JPEG picture at a place in the canvas. The system does this one.
    typealias Jpeg = @Sendable (Data, UnsafeMutableRawPointer, Int, Int, Int) -> Bool
    private(set) var canvas: Canvas?, name = "", counts: [Int32: Int] = [:]
    private var wire: Wire?, over = false, awake = true, asked: TimeInterval = 0
    private let lock = NSLock(), jpeg: Jpeg
    private let zips = (0..<4).map { _ in Inflater() }, zip = Inflater(), packed = Store(), plain = Store()

    /// These are called on the thread of the connection. `drew` gives the part that changed.
    var started: @Sendable (Canvas, String) -> Void = { _, _ in }, drew: @Sendable (Canvas, Int, Int, Int, Int) -> Void = { _, _, _, _, _ in }, ended: @Sendable (RemoteTrouble) -> Void = { _ in }
    /// Text that was copied on the computer.
    var heard: @Sendable (String) -> Void = { _ in }

    init(jpeg: @escaping Jpeg) { self.jpeg = jpeg }

    func start(_ address: String, password: String) {
        let t = Thread { [self] in
            do { let w = try Wire(address); if try begin(w, password) { while !stopped { try listen(w) } } }
            catch let e as RemoteTrouble { if !stopped { ended(e) } }
            catch { if !stopped { ended(RemoteTrouble(text: "O computador mandou uma imagem que não entendi.")) } }
            lock.lock(); wire = nil; lock.unlock()
        }
        t.stackSize = 1 << 20; t.qualityOfService = .userInitiated; t.start()
    }

    private var stopped: Bool { lock.lock(); defer { lock.unlock() }; return over }
    func stop() { lock.lock(); over = true; let w = wire; lock.unlock(); w?.hangUp() }
    /// No new pictures while nobody sees them.
    func wake(_ on: Bool) { lock.lock(); awake = on; lock.unlock() }

    // MARK: the first words

    private func begin(_ w: Wire, _ password: String) throws -> Bool {
        lock.lock(); wire = w; let gone = over; lock.unlock(); if gone { return false }
        let hello = String(decoding: try w.bytes(12), as: UTF8.self)
        guard hello.hasPrefix("RFB "), let minor = Int(hello.dropFirst(8).prefix(3)) else { throw RemoteTrouble(text: "Esse endereço respondeu, mas não é um TightVNC Server.", passing: false) }
        let v = minor >= 8 ? 8 : minor == 7 ? 7 : 3
        w.send(Array("RFB 003.00\(v)\n".utf8))
        func reason() throws -> String { String(decoding: try w.bytes(min(try w.u32(), 2000)), as: UTF8.self) }
        var kind: Int
        if v == 3 { kind = try w.u32() } else {
            let kinds = try w.bytes(try w.u8()).map(Int.init)
            kind = kinds.contains(2) && !password.isEmpty ? 2 : kinds.contains(1) ? 1 : kinds.contains(2) ? 2 : kinds.isEmpty ? 0 : -1
            if kind > 0 { w.send([UInt8(kind)]) }
        }
        if kind == 0 {
            let r = try reason()
            throw RemoteTrouble(text: "O computador recusou: \(r)", passing: false)
        }
        guard kind == 1 || kind == 2 else { throw RemoteTrouble(text: "O computador só aceita um tipo de senha que o Óculos não conhece. No Windows, use o TightVNC 2.8, com senha de até 8 letras.", passing: false) }
        if kind == 2 {
            guard !password.isEmpty else { throw RemoteTrouble(text: "Falta a senha do TightVNC, na tela inicial do Óculos.", passing: false) }
            w.send(RemoteScreen.answer(try w.bytes(16), password))
        }
        if kind == 2 || v == 8 {
            let r = try w.u32()
            guard r == 0 else {
                let why = v == 8 ? try reason() : ""
                // Trying a wrong password again and again makes the computer lock the door.
                throw RemoteTrouble(text: why.isEmpty || why.lowercased().contains("auth") || why.lowercased().contains("password") ? "A senha não confere. Escreva na tela inicial a senha que você criou no TightVNC." : "O computador recusou: \(why)", passing: false)
            }
        }
        w.send([1]) // others may stay connected
        let wide = try w.u16(), high = try w.u16(); try w.skip(16)
        name = String(decoding: try w.bytes(min(try w.u32(), 4000)), as: UTF8.self)
        // 32 bits, 8 for each colour, blue first.
        w.send([0, 0, 0, 0, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0])
        // Tight, ZRLE, copy, plain; the picture may change size; good JPEG, light compression.
        let kinds: [Int32] = [7, 16, 1, 0, -223, -24, -253]
        var wish: [UInt8] = [2, 0, 0, UInt8(kinds.count)]
        for k in kinds { wish += RemoteScreen.four(UInt32(bitPattern: k)) }
        w.send(wish)
        try resize(wide, high); w.patience(0); ask(w, all: true)
        return true
    }

    /// The password hides the 16 bytes the computer sent. VNC reads the bits of the password backwards.
    static func answer(_ challenge: [UInt8], _ password: String) -> [UInt8] {
        var key = [UInt8](repeating: 0, count: 8), out = [UInt8](repeating: 0, count: 16), n = 0
        for (i, b) in password.utf8.prefix(8).enumerated() {
            var from = b, turned: UInt8 = 0
            for _ in 0..<8 { turned = (turned << 1) | (from & 1); from >>= 1 }
            key[i] = turned
        }
        _ = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmDES), CCOptions(kCCOptionECBMode), key, 8, nil, challenge, 16, &out, 16, &n)
        return out
    }

    private func resize(_ w: Int, _ h: Int) throws {
        guard w > 0, h > 0, w <= 16384, h <= 16384, w * h <= 1 << 26 else { throw RemoteTrouble(text: "A tela do computador tem um tamanho que não consigo mostrar.", passing: false) }
        let c = Canvas(w, h); canvas = c; started(c, name)
    }

    private func ask(_ w: Wire, all: Bool = false) {
        guard let c = canvas else { return }
        w.send([3, all ? 0 : 1, 0, 0, 0, 0, UInt8(c.width >> 8), UInt8(c.width & 255), UInt8(c.height >> 8), UInt8(c.height & 255)])
    }

    // MARK: mouse and keys

    /// `buttons`: 1 left, 4 right, 8 wheel up, 16 wheel down.
    func mouse(_ x: Int, _ y: Int, _ buttons: UInt8) { say([5, buttons, UInt8(x >> 8 & 255), UInt8(x & 255), UInt8(y >> 8 & 255), UInt8(y & 255)]) }
    func key(_ code: UInt32) { for down in [UInt8(1), 0] { var b: [UInt8] = [4, down, 0, 0]; b += RemoteScreen.four(code); say(b) } }
    /// Puts plain text on the clipboard of the computer.
    func copy(_ t: String) { let u = Array(t.utf8); var b: [UInt8] = [6, 0, 0, 0]; b += RemoteScreen.four(UInt32(u.count)); say(b + u) }
    func type(_ t: String) { for u in t.precomposedStringWithCanonicalMapping.unicodeScalars { key(RemoteScreen.code(u)) } }
    static func code(_ u: Unicode.Scalar) -> UInt32 {
        switch u.value { case 10, 13: return 0xff0d; case 9: return 0xff09; case 32...126, 160...255: return u.value; default: return 0x0100_0000 + u.value }
    }
    /// A number as four bytes, the largest first.
    private static func four(_ n: UInt32) -> [UInt8] { [UInt8(truncatingIfNeeded: n >> 24), UInt8(truncatingIfNeeded: n >> 16), UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)] }
    private func say(_ b: [UInt8]) { lock.lock(); let w = wire; lock.unlock(); w?.send(b) }

    // MARK: pictures

    private func listen(_ w: Wire) throws {
        switch try w.u8() {
        case 0:
            try w.skip(1); let n = try w.u16(); var a = (Int.max, Int.max), b = (0, 0), fresh = false
            for _ in 0..<n {
                let x = try w.u16(), y = try w.u16(), wide = try w.u16(), high = try w.u16(), kind = Int32(truncatingIfNeeded: try w.u32())
                if kind == -223 { try resize(wide, high); a = (Int.max, Int.max); b = (0, 0); fresh = true; continue }
                guard let c = canvas, x + wide <= c.width, y + high <= c.height else { throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.") }
                if wide == 0 || high == 0 { continue }; counts[kind, default: 0] += 1
                switch kind {
                case 0: try raw(w, c, x, y, wide, high)
                case 1: try copy(w, c, x, y, wide, high)
                case 7: try tight(w, c, x, y, wide, high)
                case 16: try zrle(w, c, x, y, wide, high)
                default: throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.")
                }
                a = (min(a.0, x), min(a.1, y)); b = (max(b.0, x + wide), max(b.1, y + high))
            }
            if let c = canvas, b.0 > a.0 { drew(c, a.0, a.1, b.0 - a.0, b.1 - a.1) }
            while !stopped { lock.lock(); let on = awake; lock.unlock(); if on { break }; usleep(100_000) }
            // No more often than the iPad draws.
            let gap = 0.016 - (ProcessInfo.processInfo.systemUptime - asked); if gap > 0 { usleep(UInt32(gap * 1_000_000)) }
            asked = ProcessInfo.processInfo.systemUptime; ask(w, all: fresh)
        case 1: try w.skip(3); try w.skip(try w.u16() * 6)
        case 2: break
        case 3:
            try w.skip(3); let n = try w.u32()
            if n <= 4096 { let b = try w.bytes(n); heard(String(decoding: b, as: UTF8.self)) } else { try w.skip(n) }
        default: throw RemoteTrouble(text: "O computador mandou algo que não entendi.")
        }
    }

    private func raw(_ w: Wire, _ c: Canvas, _ x: Int, _ y: Int, _ wide: Int, _ high: Int) throws {
        for j in 0..<high {
            let p = c.base + (y + j) * c.width + x
            try p.withMemoryRebound(to: UInt8.self, capacity: wide * 4) { try w.read(wide * 4, into: $0) }
            var i = 0; while i < wide { p[i] |= 0xff00_0000; i &+= 1 }
        }
    }

    private func copy(_ w: Wire, _ c: Canvas, _ x: Int, _ y: Int, _ wide: Int, _ high: Int) throws {
        let fx = try w.u16(), fy = try w.u16()
        guard fx + wide <= c.width, fy + high <= c.height else { throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.") }
        // From the end that is not overwritten first.
        for k in 0..<high { let j = fy < y ? high - 1 - k : k; memmove(c.base + (y + j) * c.width + x, c.base + (fy + j) * c.width + fx, wide * 4) }
    }

    @inline(__always) private func rgb(_ p: UnsafePointer<UInt8>) -> UInt32 { 0xff00_0000 | UInt32(p[0]) << 16 | UInt32(p[1]) << 8 | UInt32(p[2]) }
    @inline(__always) private func bgr(_ p: UnsafePointer<UInt8>) -> UInt32 { 0xff00_0000 | UInt32(p[2]) << 16 | UInt32(p[1]) << 8 | UInt32(p[0]) }

    private func length(_ w: Wire) throws -> Int {
        var n = 0
        for i in 0..<3 { let b = try w.u8(); n |= (i == 2 ? b : b & 127) << (7 * i); if b & 128 == 0 { break } }
        return n
    }

    private func tight(_ w: Wire, _ c: Canvas, _ x: Int, _ y: Int, _ wide: Int, _ high: Int) throws {
        let how = try w.u8(), at = c.base + y * c.width + x
        for i in 0..<4 where how >> i & 1 == 1 { zips[i].reset() }
        switch how >> 4 {
        case 8:
            let v = rgb(try w.bytes(3)); for j in 0..<high { (at + j * c.width).update(repeating: v, count: wide) }
        case 9:
            let n = try length(w), p = packed.atLeast(n); try w.read(n, into: p)
            guard jpeg(Data(bytes: p, count: n), at, wide, high, c.stride) else { throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.") }
        case 0..<8:
            let filter = how & 0x40 != 0 ? try w.u8() : 0
            var colours = [UInt32]()
            if filter == 1 { let n = try w.u8() + 1, b = try w.bytes(n * 3); colours = b.withUnsafeBufferPointer { b in (0..<n).map { rgb(b.baseAddress! + $0 * 3) } } }
            guard filter < 3 else { throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.") }
            let row = filter != 1 ? wide * 3 : colours.count <= 2 ? (wide + 7) / 8 : wide, size = row * high, out = plain.atLeast(size)
            if size < 12 { try w.read(size, into: out) } else {
                let n = try length(w), p = packed.atLeast(n); try w.read(n, into: p)
                guard try zips[how >> 4 & 3].run(p, n, out, size) == size else { throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.") }
            }
            if filter == 1 {
                let many = colours.count; colours += Array(repeating: 0xff00_0000, count: 256 - many)
                colours.withUnsafeBufferPointer { t in
                    let t = t.baseAddress!
                    for j in 0..<high {
                        let q = at + j * c.width, s = out + j * row; var i = 0
                        if many <= 2 { while i < wide { q[i] = t[Int(s[i >> 3] >> UInt8(7 - i & 7) & 1)]; i &+= 1 } } else { while i < wide { q[i] = t[Int(s[i])]; i &+= 1 } }
                    }
                }
            } else {
                if filter == 2 { slope(out, wide, high) }
                for j in 0..<high { let q = at + j * c.width; var s = UnsafePointer(out + j * row), i = 0; while i < wide { q[i] = rgb(s); s += 3; i &+= 1 } }
            }
        default: throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.")
        }
    }

    /// Each point was sent as the difference from what its neighbours suggest.
    private func slope(_ p: UnsafeMutablePointer<UInt8>, _ wide: Int, _ high: Int) {
        let row = wide * 3
        for j in 0..<high { for i in 0..<row {
            let k = j * row + i, left = i > 2 ? Int(p[k - 3]) : 0, up = j > 0 ? Int(p[k - row]) : 0, both = i > 2 && j > 0 ? Int(p[k - row - 3]) : 0
            p[k] = p[k] &+ UInt8(max(0, min(255, left + up - both)))
        } }
    }

    private func zrle(_ w: Wire, _ c: Canvas, _ x0: Int, _ y0: Int, _ wide: Int, _ high: Int) throws {
        let n = try w.u32(); guard n <= 1 << 28 else { throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.") }
        let p = packed.atLeast(n); try w.read(n, into: p)
        // Never more than this comes out: a tile is at worst one byte of length for every point, and its palette.
        let tiles = ((wide + 63) / 64) * ((high + 63) / 64), room = wide * high * 4 + tiles * 400 + 16
        let out = plain.atLeast(room), got = try zip.run(p, n, out, room)
        var s = UnsafePointer(out); let end = s + got
        func need(_ k: Int) throws { if end - s < k { throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.") } }
        func run() throws -> Int { var l = 1; while true { try need(1); let b = Int(s[0]); s += 1; l += b; if b != 255 { return l } } }
        for y in Swift.stride(from: y0, to: y0 + high, by: 64) { for x in Swift.stride(from: x0, to: x0 + wide, by: 64) {
            let tw = min(64, x0 + wide - x), th = min(64, y0 + high - y), at = c.base + y * c.width + x
            try need(1); let how = Int(s[0]); s += 1
            if how == 0 {
                try need(tw * th * 3)
                for j in 0..<th { let q = at + j * c.width; var i = 0; while i < tw { q[i] = bgr(s); s += 3; i &+= 1 } }
                continue
            }
            var t = [UInt32](repeating: 0xff00_0000, count: 128); let many = how & 127
            try need(many * 3); for i in 0..<many { t[i] = bgr(s); s += 3 }
            if how == 1 { for j in 0..<th { (at + j * c.width).update(repeating: t[0], count: tw) } }
            else if how <= 16 {
                let bits = many == 2 ? 1 : many <= 4 ? 2 : 4, row = (tw * bits + 7) / 8, mask = 1 << bits - 1; try need(row * th)
                t.withUnsafeBufferPointer { t in
                    for j in 0..<th { let q = at + j * c.width; var i = 0; while i < tw { let b = i &* bits; q[i] = t[Int(s[b >> 3]) >> (8 - bits - b & 7) & mask]; i &+= 1 }; s += row }
                }
            } else if how == 128 || how >= 130 {
                var k = 0
                while k < tw * th {
                    let v: UInt32, l: Int
                    if how == 128 { try need(3); v = bgr(s); s += 3; l = try run() } else { try need(1); let b = Int(s[0]); s += 1; v = t[b & 127]; l = b & 128 != 0 ? try run() : 1 }
                    guard k + l <= tw * th else { throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.") }
                    var left = l
                    while left > 0 { let i = k % tw, m = min(left, tw - i); (at + k / tw * c.width + i).update(repeating: v, count: m); k += m; left -= m }
                }
            } else { throw RemoteTrouble(text: "O computador mandou uma imagem que não entendi.") }
        } }
    }
}
