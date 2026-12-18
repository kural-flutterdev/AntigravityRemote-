import dgram from 'node:dgram';
import { getLanAddresses } from './config.mjs';

const DISCOVER_MAGIC = 'ANTIGRAVITY_REMOTE_DISCOVER';

export class LanDiscovery {
  #socket = null;
  #timer = null;
  #config;
  #getStatus;

  constructor(configStore, getStatus) {
    this.#config = configStore;
    this.#getStatus = getStatus;
  }

  start() {
    if (this.#socket) return;
    const sock = dgram.createSocket({ type: 'udp4', reuseAddr: true });
    this.#socket = sock;

    sock.on('error', () => {
      // Non-fatal if discovery port is blocked by firewall/OS
    });

    sock.on('message', (msg, rinfo) => {
      const text = msg.toString('utf-8').trim();
      if (text === DISCOVER_MAGIC || text.startsWith('{')) {
        const payload = this.#buildAnnouncement();
        sock.send(payload, rinfo.port, rinfo.address, () => {});
      }
    });

    sock.bind(this.#config.discoveryPort, '0.0.0.0', () => {
      try {
        sock.setBroadcast(true);
      } catch {
        // Ignore
      }
      this.#broadcast();
      this.#timer = setInterval(() => this.#broadcast(), 5000);
    });
  }

  #buildAnnouncement() {
    const status = this.#getStatus();
    return Buffer.from(
      JSON.stringify({
        service: 'antigravity-remote',
        version: 1,
        name: this.#config.deviceName,
        hosts: getLanAddresses().map((x) => x.address),
        port: this.#config.port,
        sidecarConnected: status.sidecarConnected,
        requiresPin: true,
      })
    );
  }

  #broadcast() {
    if (!this.#socket) return;
    const payload = this.#buildAnnouncement();
    try {
      this.#socket.send(payload, this.#config.discoveryPort, '255.255.255.255', () => {});
    } catch {
      // Ignore broadcast errors
    }
  }

  stop() {
    if (this.#timer) {
      clearInterval(this.#timer);
      this.#timer = null;
    }
    if (this.#socket) {
      try {
        this.#socket.close();
      } catch {
        // Ignore
      }
      this.#socket = null;
    }
  }
}
