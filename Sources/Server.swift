import CryptoKit
import Foundation
import Network
import Security

/// One TLS port serving the viewer page and its WebSocket.
/// Browsers only expose the fast video decoder (WebCodecs) to HTTPS pages.
final class Server {
    let queue: DispatchQueue
    let token: String
    private var listeners: [NWListener] = []
    private let page: Data
    var onClient: ((Client, _ width: Int, _ height: Int) -> Void)?
    var onState: ((String?) -> Void)?

    init(queue: DispatchQueue, token: String, page: Data) { self.queue = queue; self.token = token; self.page = page }

    func start(port: UInt16, identity: SecIdentity) throws {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity)!)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        try listen(NWParameters(tls: tls, tcp: Server.tcp()), port: port)
    }

    /// Plain HTTP reachable from this Mac only; adb carries it over the USB cable.
    func startLoopback(port: UInt16) throws {
        let p = NWParameters(tls: nil, tcp: Server.tcp())
        p.requiredInterfaceType = .loopback
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        try listen(p, port: port)
    }

    private static func tcp() -> NWProtocolTCP.Options {
        let t = NWProtocolTCP.Options(); t.noDelay = true; t.connectionTimeout = 10; return t
    }

    private func listen(_ params: NWParameters, port: UInt16) throws {
        params.serviceClass = .interactiveVideo
        params.allowLocalEndpointReuse = true
        let l = params.requiredLocalEndpoint == nil ? try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!) : try NWListener(using: params)
        l.stateUpdateHandler = { [weak self] s in
            if case .failed(let e) = s { self?.onState?("Port \(port) unavailable: \(e.localizedDescription)") }
        }
        l.newConnectionHandler = { [weak self] c in
            guard let self else { return c.cancel() }
            c.start(queue: self.queue)
            // Drop connections that never send a request.
            let limit = DispatchWorkItem { c.cancel() }
            self.queue.asyncAfter(deadline: .now() + 15, execute: limit)
            self.readRequest(c, Data(), limit)
        }
        l.start(queue: queue)
        listeners.append(l)
    }

    private func readRequest(_ c: NWConnection, _ got: Data, _ limit: DispatchWorkItem) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] d, _, end, err in
            guard let self, let d, err == nil else { limit.cancel(); return c.cancel() }
            let buf = got + d
            guard let r = buf.range(of: Data("\r\n\r\n".utf8)) else {
                if end || buf.count > 16384 { limit.cancel(); return c.cancel() }
                return self.readRequest(c, buf, limit)
            }
            limit.cancel()
            self.respond(c, String(decoding: buf[..<r.lowerBound], as: UTF8.self))
        }
    }

    private func respond(_ c: NWConnection, _ head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET", let u = URLComponents(string: String(parts[1])) else {
            return reply(c, "400 Bad Request", Data())
        }
        let q = Dictionary((u.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard same(q["k"] ?? "", token) else { return reply(c, "403 Forbidden", Data("Scan the code shown on the Mac.".utf8)) }
        if u.path == "/" { return reply(c, "200 OK", page, "text/html; charset=utf-8") }
        if u.path == "/ping" { return reply(c, "204 No Content", Data()) }
        let key = lines.first { $0.lowercased().hasPrefix("sec-websocket-key:") }?
            .split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces)
        guard u.path == "/ws", let key else { return reply(c, "404 Not Found", Data()) }
        let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        c.send(content: Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8),
               completion: .idempotent)
        onClient?(Client(c, page: q["v"] ?? "", home: q["home"] == "1"), Int(q["w"] ?? "") ?? 2560, Int(q["h"] ?? "") ?? 1600)
    }

    private func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        return x.count == y.count && zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func reply(_ c: NWConnection, _ status: String, _ body: Data, _ type: String = "text/plain; charset=utf-8") {
        let h = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
        c.send(content: Data(h.utf8) + body, contentContext: .finalMessage, isComplete: true,
               completion: .contentProcessed { _ in c.cancel() })
    }
}

/// The connected tablet. Used only on the server queue.
final class Client {
    private let c: NWConnection
    /// Identifies one open page, so its move between USB and Wi-Fi is not mistaken for another device.
    let page: String
    /// Loaded over USB, so it can switch links by itself.
    let home: Bool
    private var buf: [UInt8] = []
    private(set) var open = true
    var onText: ((String) -> Void)?
    var onClose: (() -> Void)?

    var isUSB: Bool { c.currentPath?.usesInterfaceType(.loopback) ?? false }

    init(_ c: NWConnection, page: String, home: Bool) { self.c = c; self.page = page; self.home = home }

    /// Cuts the line without a goodbye, as pulling the cable does.
    func cut() { guard open else { return }; open = false; c.forceCancel(); onClose?() }

    func begin() { read() }

    func send(binary d: Data) { frame(0x82, d) }
    func send(text s: String) { frame(0x81, Data(s.utf8)) }

    func close(_ code: UInt16 = 1000) {
        guard open else { return }
        frame(0x88, Data([UInt8(code >> 8), UInt8(code & 255)]))
        finish()
    }

    private func finish() {
        guard open else { return }
        open = false
        c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [c] _ in c.cancel() })
        onClose?()
    }

    private func frame(_ op: UInt8, _ d: Data) {
        guard open else { return }
        var h = Data([op])
        if d.count < 126 { h.append(UInt8(d.count)) }
        else if d.count < 65536 { h.append(contentsOf: [126, UInt8(d.count >> 8), UInt8(d.count & 255)]) }
        else { h.append(127); for s in stride(from: 56, through: 0, by: -8) { h.append(UInt8(d.count >> s & 255)) } }
        c.send(content: h + d, completion: .contentProcessed { [weak self] e in if e != nil { self?.finish() } })
    }

    private func read() {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, end, err in
            guard let self, self.open else { return }
            if let d { self.buf.append(contentsOf: d) }
            guard self.parse(), err == nil, !end else { return self.finish() }
            self.read()
        }
    }

    /// The viewer only ever sends tiny messages; anything else ends the connection.
    private func parse() -> Bool {
        while buf.count >= 6 {
            let op = buf[0] & 15, n = Int(buf[1] & 127)
            guard buf[1] & 128 != 0, n < 126 else { return false }
            guard buf.count >= 6 + n else { return true }
            let body = (0..<n).map { buf[6 + $0] ^ buf[2 + $0 % 4] }
            buf.removeFirst(6 + n)
            switch op {
            case 1: onText?(String(decoding: body, as: UTF8.self))
            case 8: return false
            case 9: frame(0x8A, Data(body))
            default: break
            }
        }
        return true
    }
}

enum Identity {
    /// Creates a self-signed certificate once and keeps it, so the tablet is only asked to trust it once.
    static func load(from dir: URL) throws -> SecIdentity {
        let p12 = dir.appendingPathComponent("identity.p12")
        if !FileManager.default.fileExists(atPath: p12.path) {
            let key = dir.appendingPathComponent("key.pem").path, crt = dir.appendingPathComponent("cert.pem").path
            defer { try? FileManager.default.removeItem(atPath: key); try? FileManager.default.removeItem(atPath: crt) }
            try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", crt, "-days", "3650", "-subj", "/CN=TabScreen"])
            try openssl(["pkcs12", "-export", "-inkey", key, "-in", crt, "-out", p12.path, "-passout", "pass:tabscreen"])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p12.path)
        }
        var items: CFArray?
        let opts = [kSecImportExportPassphrase: "tabscreen", kSecImportToMemoryOnly: true] as [CFString: Any]
        let st = SecPKCS12Import(try Data(contentsOf: p12) as CFData, opts as CFDictionary, &items)
        guard st == errSecSuccess, let first = (items as? [[CFString: Any]])?.first, let id = first[kSecImportItemIdentity] else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(st))
        }
        return id as! SecIdentity
    }

    private static func openssl(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl"); p.arguments = args
        p.standardError = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw NSError(domain: "openssl", code: Int(p.terminationStatus)) }
    }
}
