"""Pretends to be the tablet: connects over loopback, acknowledges frames, reports speed.
Usage: python3 tests/fake_tablet.py [seconds]"""
import base64, os, socket, struct, sys, time
secs = float(sys.argv[1]) if len(sys.argv) > 1 else 6
tok = open(os.path.expanduser("~/Library/Application Support/TabScreen/token")).read()
s = socket.create_connection(("127.0.0.1", 8788), 5)
s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
s.sendall(f"GET /ws?k={tok}&w=2560&h=1600 HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nSec-WebSocket-Key: {base64.b64encode(os.urandom(16)).decode()}\r\n\r\n".encode())
f = s.makefile("rb")
print(f.readline().decode().strip())
while f.readline().strip(): pass
def send(t):
    m = os.urandom(4); b = t.encode()
    s.sendall(bytes([0x81, 0x80 | len(b)]) + m + bytes(c ^ m[i % 4] for i, c in enumerate(b)))
t0 = time.time(); beat = 0; times = []; size = 0; out = open("/tmp/tabscreen.h264", "wb")
s.settimeout(1)
def exact(n):
    global beat
    d = b""
    while len(d) < n:
        if time.time() - beat > 1: send("h"); beat = time.time()
        if time.time() - t0 > secs: raise SystemExit
        try: c = s.recv(n - len(d))
        except socket.timeout: continue
        if not c: raise SystemExit
        d += c
    return d
f = None
try:
    while True:
        op, n = exact(2)
        n &= 127
        if n == 126: n = struct.unpack(">H", exact(2))[0]
        elif n == 127: n = struct.unpack(">Q", exact(8))[0]
        d = exact(n)
        if op == 0x82:
            q = struct.unpack(">I", d[1:5])[0]
            send(f"r{q}"); send(f"d{q}")
            if not times: print(f"first frame after {time.time()-t0:.2f}s, key={d[0]}, {n} bytes")
            times.append(time.time()); size += n; out.write(d[5:])
        elif op == 0x81: print("message:", d.decode())
        else: print("closed", d.hex()); break
finally:
    span = (times[-1] - times[0]) if len(times) > 1 else 0
    print(f"{len(times)} frames, {len(times)/span if span else 0:.1f} fps, {size/1e6:.2f} MB")
