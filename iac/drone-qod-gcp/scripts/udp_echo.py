#!/usr/bin/env python3
"""udp_echo.py <bind_ip> <port>: UDP echo server (core VM, N6 side)."""
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind((sys.argv[1], int(sys.argv[2])))
while True:
    d, a = s.recvfrom(2048); s.sendto(d, a)
