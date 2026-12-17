import socket, struct, sys, traceback

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.bind(("127.0.0.1", 19001))
sock.settimeout(60)
GW_MAC = bytes.fromhex("52550a000202")
seen = 0
try:
    while seen < 3:
        data, addr = sock.recvfrom(2048)
        print(f"peer: got {len(data)} bytes from {addr}", flush=True)
        print("  hex:", data[:44].hex(), flush=True)
        if len(data) >= 42:
            print("  dst:", data[0:6].hex(), "src:", data[6:12].hex(),
                  "type:", data[12:14].hex(), flush=True)
            print("  oper:", data[20:22].hex(), "spa:", data[28:32].hex(),
                  "tpa:", data[38:42].hex(), flush=True)
        if len(data) >= 42 and data[12:14] == b"\x08\x06":
            oper = struct.unpack(">H", data[20:22])[0]
            if oper == 1:
                dst_mac = data[6:12]
                spa = data[28:32]
                sha = data[22:28]
                tpa = data[38:42]
                if tpa != bytes([10, 0, 2, 2]):
                    print("  tpa mismatch, skipping", flush=True)
                    continue
                reply = (dst_mac + GW_MAC + b"\x08\x06"
                         + struct.pack(">HHBBH", 1, 0x0800, 6, 4, 2)
                         + GW_MAC + bytes([10, 0, 2, 2]) + sha + spa)
                reply = reply.ljust(60, b"\x00")
                sock.sendto(reply, addr)
                print(f"peer: replied arp to {spa.hex()}", flush=True)
                seen += 1
except Exception:
    traceback.print_exc()
sys.exit(0)
