"""Keep the virtual machine away from the network this computer is in.

QEMU's user network lets a guest reach every address this computer can reach,
and it sends multicast on too. Home Assistant looks for devices with multicast,
so without this filter it finds, and talks to, the real devices in the house.

QEMU hands every packet of the guest to this filter. Only packets for the
internet and for the chosen ports of this computer go on. When the filter
stops, QEMU would let everything through, so it is stopped as well.
"""

import collections
import ipaddress
import socket
import threading
import time

HOST = ipaddress.ip_address("10.0.2.2")  # this computer, seen from the guest
DNS = ipaddress.ip_address("10.0.2.3")

# The servers of Home Assistant Cloud and of its login, as they are in a question
# for their address and in the first packet of a connection
CLOUD = (b"nabucasa", b"nabu\x04casa", b"nabu.casa", b"cognito-idp")
CLOUD_NAME = "Home Assistant Cloud"


def allowed(frame, host_ports, cloud=True):
    """Return if a packet of the guest may leave, and what it is.

    cloud=False also keeps everything for Home Assistant Cloud inside.
    """
    kind = int.from_bytes(frame[12:14])
    if kind == 0x0806:
        return True, "arp"
    if kind != 0x0800:
        return False, f"type {kind:#06x}"
    header = 14 + (frame[14] & 15) * 4
    protocol = frame[23]
    destination = ipaddress.ip_address(frame[30:34])
    # Only the first fragment has ports. We never need more of them
    if int.from_bytes(frame[20:22]) & 0x3FFF:
        return False, f"{destination} fragment"
    port = int.from_bytes(frame[header + 2 : header + 4]) if protocol in (6, 17) else 0
    name = f"{destination} {({1: 'icmp', 2: 'igmp', 6: 'tcp', 17: 'udp'}).get(protocol, protocol)} {port}"
    if protocol == 17 and port == 67:
        return str(destination) in ("255.255.255.255", "10.0.2.2"), name
    if not cloud and destination != HOST:
        if any(part in frame.lower() for part in CLOUD):
            return False, CLOUD_NAME
        # Another DNS server gets its questions encrypted
        if destination != DNS and port in (53, 853):
            return False, name
    if destination == DNS:
        return port == 53, name
    if destination == HOST:
        # Answers on connections this computer made come from the port of a service
        source = int.from_bytes(frame[header : header + 2])
        return protocol == 6 and (port in host_ports or source in (22222, 80, 8123)), name
    return destination.is_global and not destination.is_multicast, name


def connect(port):
    """Connect to QEMU, that just started. The guest starts after this."""
    for _ in range(50):
        try:
            return socket.create_connection(("127.0.0.1", port))
        except ConnectionRefusedError:
            time.sleep(0.2)
    raise SystemExit("FAILED: no connection to QEMU for the network filter")


def run(source, target, host_ports, cloud, dropped, stop):
    """Pass packets on until QEMU ends. Count what was dropped."""

    def read(size):
        data = bytearray()
        while len(data) < size:
            if not (part := source.recv(size - len(data))):
                raise ConnectionError
            data += part
        return bytes(data)

    try:
        while True:
            size = read(4)
            frame = read(int.from_bytes(size))
            passes, name = allowed(frame, host_ports, cloud)
            if passes:
                target.sendall(size + frame)
            else:
                dropped[name] += 1
    except OSError:
        pass
    finally:
        stop()


def start(to_filter, from_filter, host_ports, stop, cloud=True):
    """Run the filter next to a test. Returns the counter of dropped packets."""
    dropped = collections.Counter()
    arguments = (connect(to_filter), connect(from_filter), host_ports, cloud, dropped, stop)
    threading.Thread(target=run, args=arguments, daemon=True).start()
    return dropped


def options(to_filter, from_filter):
    """Return the QEMU options, for a network card with the id net0."""
    return [
        "-chardev", f"socket,id=tofilter,host=127.0.0.1,port={to_filter},server=on,wait=on",
        "-chardev", f"socket,id=fromfilter,host=127.0.0.1,port={from_filter},server=on,wait=on",
        # QEMU walks through these from last to first for packets of the guest
        "-object", "filter-redirector,id=in,netdev=net0,queue=rx,indev=fromfilter",
        "-object", "filter-redirector,id=out,netdev=net0,queue=rx,outdev=tofilter",
    ]  # fmt: skip
