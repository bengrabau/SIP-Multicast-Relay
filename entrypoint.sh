#!/bin/bash
set -e

CONFIG_DIR="/root/.baresip"
mkdir -p "$CONFIG_DIR"

: "${SIP_EXTENSION:=100}"
: "${SIP_USER:=user}"
: "${SIP_PASS:=password}"
: "${SIP_DOMAIN:=sip.example.com}"
: "${SIP_PROXY:=}"
: "${SIP_PORT:=5070}"
: "${RTP_PORT_START:=10000}"
: "${RTP_PORT_END:=10010}"
: "${MULTICAST_ADDR:=239.10.10.10}"
: "${MULTICAST_PORT:=5004}"
: "${LOG_LEVEL:=2}"

echo "Config dir: $CONFIG_DIR"

if [ -d "/usr/local/lib/baresip/modules" ]; then
    MODULE_PATH="/usr/local/lib/baresip/modules"
elif [ -d "/usr/local/share/baresip/modules" ]; then
    MODULE_PATH="/usr/local/share/baresip/modules"
else
    echo "ERROR: Cannot find baresip modules directory!"
    exit 1
fi

PROXY_CLEAN="${SIP_PROXY#sip:}"

cat > "$CONFIG_DIR/accounts" <<EOF
<sip:${SIP_EXTENSION}@${SIP_DOMAIN}>;auth_user=${SIP_USER};auth_pass=${SIP_PASS};outbound=sip:${PROXY_CLEAN};regint=600;answermode=auto
EOF

cat > "$CONFIG_DIR/config" <<EOF
module_path         ${MODULE_PATH}
audio_player        null
audio_source        null
audio_alert         null
sip_listen          0.0.0.0:${SIP_PORT}
sip_trans_bsize     128
rtp_ports           ${RTP_PORT_START}-${RTP_PORT_END}
log_level           ${LOG_LEVEL}
sip_trace           no

module              account.so
module              g711.so
module              opus.so
module              contact.so
module              menu.so

audio_codec         PCMU/8000/1
audio_codec         PCMA/8000/1
EOF

echo "" > "$CONFIG_DIR/startup"

echo "========================================="
echo "Extension: ${SIP_EXTENSION}"
echo "RTP Ports: ${RTP_PORT_START}-${RTP_PORT_END}"
echo "Multicast: ${MULTICAST_ADDR}:${MULTICAST_PORT}"
echo "========================================="

export BARESIP_MODULE_PATH="$MODULE_PATH"

# Start baresip
echo "Starting baresip..."
baresip -v -f "$CONFIG_DIR" 2>&1 &
BARESIP_PID=$!

sleep 5

# Use Python to capture and forward RTP (no external tools needed)

echo "Starting RTP forwarder (Python)..."
cat > /tmp/rtp_forwarder.py <<PYTHON
#!/usr/bin/env python3
import socket
import struct
import select
import sys

RTP_START = int(sys.argv[1])
RTP_END = int(sys.argv[2])
MCAST_ADDR = sys.argv[3]
MCAST_PORT = int(sys.argv[4])

# Create multicast sender
mcast_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
mcast_sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 1)

# Create raw socket to sniff (need root)
try:
    raw_sock = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.ntohs(0x0800))
except PermissionError:
    print("Need root for packet capture")
    exit(1)

print(f"Forwarding RTP {RTP_START}-{RTP_END} -> {MCAST_ADDR}:{MCAST_PORT}")

while True:
    packet = raw_sock.recv(65535)
    
    # Parse Ethernet header (14 bytes)
    eth_header = packet[:14]
    eth_protocol = struct.unpack('!H', eth_header[12:14])[0]
    
    # Check if IPv4 (0x0800)
    if eth_protocol != 0x0800:
        continue
    
    # Parse IP header
    ip_header = packet[14:34]
    iph = struct.unpack('!BBHHHBBH4s4s', ip_header)
    protocol = iph[6]
    
    # Check if UDP (17)
    if protocol != 17:
        continue
    
    # Get IP header length
    iph_length = (iph[0] & 0xF) * 4
    
    # Parse UDP header
    udp_start = 14 + iph_length
    udp_header = packet[udp_start:udp_start+8]
    udph = struct.unpack('!HHHH', udp_header)
    
    src_port = udph[0]
    dst_port = udph[1]
    
    # Check if destination is in RTP port range
    if RTP_START <= dst_port <= RTP_END:
        # Extract UDP payload (RTP data)
        rtp_data = packet[udp_start+8:]
        
        # Forward to multicast
        try:
            mcast_sock.sendto(rtp_data, (MCAST_ADDR, MCAST_PORT))
        except Exception as e:
            print(f"Error forwarding: {e}")
PYTHON

# Pass environment variables as arguments
python3 /tmp/rtp_forwarder.py ${RTP_PORT_START} ${RTP_PORT_END} ${MULTICAST_ADDR} ${MULTICAST_PORT} &

wait $BARESIP_PID