# Baresip SIP to Multicast RTP Relay

A Docker-based solution that registers a SIP extension and forwards incoming call audio (RTP) to a multicast address. Perfect for broadcasting SIP calls to multiple receivers.

## Overview

This service:
- Registers with a SIP server (3CX/Asterisk/etc.) via a proxy
- Auto-answers incoming calls
- Captures RTP audio packets
- Forwards audio to a multicast address for distribution

## Architecture

```
SIP Server → SBC/Proxy → Baresip (Docker) → Multicast (239.x.x.x)
                                ↓
                         Python Packet Forwarder
```

## Requirements

- Docker & Docker Compose
- Host networking mode (for multicast)
- Root/privileged container (for packet capture)

## Quick Start

### 1. Clone and Configure

```bash
git clone <your-repo>
cd <repo-directory>
```

### 2. Update `docker-compose.yml`

Edit the environment variables for your SIP setup:

```yaml
services:
  multicast-proxy:
    network_mode: host
    image: sip-multicast
    environment:
      - SIP_EXTENSION=118              # Your extension number
      - SIP_USER=YourAuthUsername      # SIP auth username
      - SIP_PASS=YourPassword          # SIP auth password
      - SIP_DOMAIN=sip.example.com     # SIP domain
      - SIP_PROXY=192.168.1.100        # SIP proxy/SBC IP
      - SIP_PORT=5070                  # Baresip SIP port (avoid 5060 if SBC on same host)
      - MULTICAST_ADDR=239.10.10.10    # Multicast destination
      - MULTICAST_PORT=5004            # Multicast port
      - LOG_LEVEL=2                    # 0=debug, 2=info, 6=error
```

**Important Notes:**
- `SIP_EXTENSION`: The extension number that appears in From/To headers
- `SIP_USER`: The authentication username (may differ from extension)
- `SIP_PORT`: Use a different port than your SBC (e.g., 5070 if SBC uses 5060)

### 3. Build and Run

```bash
docker-compose build
docker-compose up -d
```

### 4. Verify Registration

```bash
docker-compose logs -f multicast-proxy
```

Look for:
```
118@sip.example.com: (prio 0) {0/UDP/v4} 200 OK () [1 binding]
```

## Testing

### Test 1: Check Registration
```bash
# Should show successful registration
docker-compose logs multicast-proxy | grep "200 OK"
```

### Test 2: Make a Test Call
Call the extension from another phone.

### Test 3: Verify Multicast Output

On the **same host** or another machine on the network:

```bash
# Listen to multicast stream
socat UDP4-RECV:5004,bind=239.10.10.10,ip-add-membership=239.10.10.10:0.0.0.0,reuseaddr - | hexdump -C
```

During a call, you should see RTP data flowing.

### Test 4: Monitor with tcpdump

```bash
# Check multicast packets
sudo tcpdump -i any -n host 239.10.10.10
```

## Configuration Reference

### Environment Variables

| Variable | Description | Default | Example |
|----------|-------------|---------|---------|
| `SIP_EXTENSION` | Extension number | 100 | 118 |
| `SIP_USER` | Auth username | user | OHy99TdrYW |
| `SIP_PASS` | Auth password | password | secretpass123 |
| `SIP_DOMAIN` | SIP domain | sip.example.com | pbx.company.com |
| `SIP_PROXY` | Proxy IP | - | 192.168.1.100 |
| `SIP_PORT` | Baresip listen port | 5070 | 5070 |
| `RTP_PORT_START` | RTP port range start | 10000 | 10000 |
| `RTP_PORT_END` | RTP port range end | 10010 | 10010 |
| `MULTICAST_ADDR` | Multicast IP | 239.10.10.10 | 239.10.10.10 |
| `MULTICAST_PORT` | Multicast port | 5004 | 5004 |
| `LOG_LEVEL` | Logging verbosity | 2 | 0 (debug) |

### Codec Support

Currently configured codecs (in order of preference):
- PCMU (G.711 μ-law)
- PCMA (G.711 A-law)

## Troubleshooting

### Registration Fails with "403 Invalid credentials"

**Issue:** Authentication username doesn't match.

**Solution:** Verify `SIP_USER` is the correct auth username (not just the extension number). Check your PBX configuration.

### Registration Fails with "Destination address required"

**Issue:** Account configuration format error.

**Solution:** Ensure account format in `accounts` file is:
```
<sip:EXTENSION@DOMAIN>;auth_user=USERNAME;auth_pass=PASSWORD;outbound=sip:PROXY;regint=600;answermode=auto
```

### Call Rings But Doesn't Answer

**Issue:** Auto-answer not configured correctly.

**Solution:** Ensure `answermode=auto` is in the accounts file (after the `>`), not in the config file.

### Port Conflict: "Address already in use"

**Issue:** Another service (like 3CX SBC) is using port 5060.

**Solution:** 
- Set `SIP_PORT=5070` (or another free port)
- Ensure baresip and SBC use different ports

### No Multicast Traffic

**Issue:** RTP forwarder not capturing packets.

**Solution:**
1. Check Python forwarder is running: `docker-compose logs multicast-proxy | grep "Forwarding RTP"`
2. Verify RTP is arriving: Look for "rtprecv: incoming rtp" in logs
3. Ensure container has packet capture permissions (runs as root via `network_mode: host`)

### High CPU Usage / Packet Loops

**Issue:** Old iptables rules causing packet duplication.

**Solution:** This shouldn't happen with the Python packet capture method. If it does, restart the container:
```bash
docker-compose down
docker-compose up -d
```

## Architecture Details

### How It Works

1. **Baresip** registers with the SIP server and auto-answers calls
2. **Python Packet Forwarder** uses raw sockets to capture RTP packets destined for baresip's ports
3. Captured RTP payloads are extracted and forwarded to the multicast address
4. Multiple receivers can join the multicast group to receive the audio stream

### Why Python Packet Capture?

- **Non-invasive:** Doesn't bind to RTP ports (baresip can still receive)
- **Efficient:** Only captures relevant UDP traffic
- **No loops:** One-way forwarding prevents packet duplication issues
- **Simple:** No external dependencies beyond Python3 standard library

## Advanced Configuration

### Using with Multiple Extensions

Deploy multiple containers with different configurations:

```yaml
services:
  multicast-ext-101:
    network_mode: host
    image: sip-multicast
    environment:
      - SIP_EXTENSION=101
      - SIP_PORT=5071
      - RTP_PORT_START=10100
      - MULTICAST_PORT=5101

  multicast-ext-102:
    network_mode: host
    image: sip-multicast
    environment:
      - SIP_EXTENSION=102
      - SIP_PORT=5072
      - RTP_PORT_START=10200
      - MULTICAST_PORT=5102
```

### Adjusting Audio Quality

To prioritize different codecs, edit `entrypoint.sh`:

```bash
# For better quality, prioritize opus
audio_codec         opus/48000/2
audio_codec         G722/8000/1
audio_codec         PCMU/8000/1
```

### Custom RTP Port Range

If your firewall requires specific ports:

```yaml
environment:
  - RTP_PORT_START=20000
  - RTP_PORT_END=20099
```

## Monitoring

### View Live Logs
```bash
docker-compose logs -f multicast-proxy
```

### Key Log Messages

**Successful registration:**
```
118@domain.com: (prio 0) {0/UDP/v4} 200 OK () [1 binding]
```

**Incoming call:**
```
ua: sipsess connect via UDP
Call established: sip:103@domain.com
```

**RTP flowing:**
```
rtprecv: incoming rtp for 'audio' established, receiving from IP:PORT
```

## Security Considerations

- This container runs with host networking and requires root for packet capture
- SIP credentials are passed as environment variables (consider using Docker secrets in production)
- Multicast traffic is unencrypted (suitable for trusted networks only)

## Support

For issues:
1. Check logs: `docker-compose logs multicast-proxy`
2. Verify network connectivity to SIP proxy
3. Test with `sngrep` on host to debug SIP signaling
4. Ensure multicast routing is enabled on your network

## Credits

Built with:
- [Baresip](https://github.com/baresip/baresip) - Modular SIP user agent
- Docker & socat for networking
- Python for packet forwarding