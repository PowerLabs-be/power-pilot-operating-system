#!/usr/bin/env python3
"""Test what lan_filter.py lets out of the virtual machine."""

import ipaddress
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent / "vm"))
import lan_filter


def packet(destination, port, data=b"", protocol=17):
    """Return an Ethernet frame with a UDP (17) or TCP (6) packet."""
    ip = bytes([0x45]) + bytes(8) + bytes([protocol]) + bytes(6)
    ip += ipaddress.ip_address(destination).packed
    return bytes(12) + b"\x08\x00" + ip + bytes(2) + port.to_bytes(2) + bytes(16) + data


def question(name):
    """Return a name the way a DNS question has it."""
    return b"".join(bytes([len(part)]) + part.encode() for part in name.split(".")) + b"\0"


def hello(name):
    """Return a name the way the first packet of a TLS connection has it."""
    return b"\x16\x03\x01\0\0" + name.encode() + b"\0"


INTERNET, NAMES = "140.82.121.4", "10.0.2.3"
number = 0
# What, the packet, may it leave, and may it leave when the cloud is off
for what, frame, normal, no_cloud in (
    ("DNS", packet(NAMES, 53, question("ghcr.io")), True, True),
    ("the internet", packet(INTERNET, 443, hello("ghcr.io"), 6), True, True),
    ("our files", packet("10.0.2.2", 8055, protocol=6), True, True),
    ("another port of this computer", packet("10.0.2.2", 22, protocol=6), False, False),
    ("a device in the house", packet("192.168.1.10", 80, protocol=6), False, False),
    ("multicast", packet("224.0.0.251", 5353), False, False),
    ("DNS for the cloud", packet(NAMES, 53, question("cloud.nabucasa.com")), True, False),
    ("in capitals", packet(NAMES, 53, question("API.NabuCasa.com")), True, False),
    ("over TCP", packet(NAMES, 53, question("x.ui.nabu.casa"), 6), True, False),
    ("its login", packet(NAMES, 53, question("cognito-idp.us-east-1.amazonaws.com")), True, False),
    ("a connection to the cloud", packet(INTERNET, 443, hello("cloud.nabucasa.com"), 6), True, False),
    ("another DNS server", packet("1.1.1.1", 53, question("ghcr.io")), True, False),
    ("an encrypted one", packet("1.1.1.1", 853, protocol=6), True, False),
    ("our page that names the cloud", packet("10.0.2.2", 8055, b"nabucasa", 6), True, True),
):
    number += 1
    result = [lan_filter.allowed(frame, {8055}, cloud)[0] for cloud in (True, False)]
    if result != [normal, no_cloud]:
        sys.exit(f"not ok {number} - {what}: {result}")
    print(f"ok {number} - {what}")
print(f"1..{number}")
