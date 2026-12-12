import base64
import json
import pathlib
import select
import socket
import socketserver
import ssl
import subprocess
import sys
import threading
import time

from harness import api, check, checks, cli, curl, require_container, rules, run


PRIMARY_PORT = 18181
CHAIN_PORT = 18443
ORIGIN_PORT = 18180
EXPECTED_AUTH = 'Basic ' + base64.b64encode(b'audituser:auditpass').decode()

primary_hits = []
chain_hits = []


def relay_sockets(a, b):
    a.settimeout(5)
    b.settimeout(5)
    while True:
        ready, _, _ = select.select([a, b], [], [], 5)
        if not ready:
            return
        for src in ready:
            try:
                data = src.recv(65536)
            except OSError:
                return
            if not data:
                return
            dst = b if src is a else a
            try:
                dst.sendall(data)
            except OSError:
                return


class ThreadedTCP(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


class OriginHandler(socketserver.StreamRequestHandler):
    def handle(self):
        try:
            self.rfile.readline()
            while True:
                line = self.rfile.readline()
                if not line or not line.strip():
                    break
            body = b'linux-chained-origin-ok'
            self.wfile.write(
                f'HTTP/1.1 200 OK\r\nContent-Length: {len(body)}\r\nConnection: close\r\n\r\n'.encode() + body
            )
            self.wfile.flush()
        except OSError:
            pass


class PrimaryProxyHandler(socketserver.StreamRequestHandler):
    """Simulates the user's primary local proxy (e.g. :7890).
    Forwards CONNECT 127.0.0.1:CHAIN_PORT to the TLS landing proxy, and any other
    CONNECT target to the local origin server."""
    def handle(self):
        try:
            first = self.rfile.readline().decode().strip()
            if not first:
                return
            while True:
                line = self.rfile.readline()
                if not line or not line.strip():
                    break
            parts = first.split()
            target = parts[1] if len(parts) >= 2 else ''
            primary_hits.append(target)
            if target == f'127.0.0.1:{CHAIN_PORT}':
                dst = ('127.0.0.1', CHAIN_PORT)
            else:
                dst = ('127.0.0.1', ORIGIN_PORT)
            try:
                upstream = socket.create_connection(dst, timeout=3)
            except OSError:
                self.wfile.write(b'HTTP/1.1 502 Bad Gateway\r\n\r\n')
                self.wfile.flush()
                return
            with upstream:
                self.wfile.write(b'HTTP/1.1 200 Connection Established\r\n\r\n')
                self.wfile.flush()
                relay_sockets(self.request, upstream)
        except OSError:
            pass


class TLSChainProxyServer(ThreadedTCP):
    def __init__(self, addr, handler, ssl_ctx):
        self.ssl_ctx = ssl_ctx
        super().__init__(addr, handler)

    def get_request(self):
        sock, addr = super().get_request()
        return self.ssl_ctx.wrap_socket(sock, server_side=True), addr


class ChainProxyHandler(socketserver.StreamRequestHandler):
    """Simulates the clean HTTPS (TLS + Basic Auth) landing node (like cc:4443)."""
    def handle(self):
        try:
            first = self.rfile.readline().decode().strip()
            if not first:
                return
            headers = {}
            while True:
                line = self.rfile.readline()
                if not line or not line.strip():
                    break
                decoded = line.decode(errors='ignore')
                if ':' in decoded:
                    k, v = decoded.split(':', 1)
                    headers[k.strip().lower()] = v.strip()
            if headers.get('proxy-authorization') != EXPECTED_AUTH:
                self.wfile.write(b'HTTP/1.1 407 Proxy Authentication Required\r\n\r\n')
                self.wfile.flush()
                return
            parts = first.split()
            target = parts[1] if len(parts) >= 2 else ''
            chain_hits.append(target)
            with socket.create_connection(('127.0.0.1', ORIGIN_PORT), timeout=3) as upstream:
                self.wfile.write(b'HTTP/1.1 200 Connection Established\r\n\r\n')
                self.wfile.flush()
                relay_sockets(self.request, upstream)
        except OSError:
            pass


def make_self_signed_context():
    cert = '/tmp/chain-cert.pem'
    key = '/tmp/chain-key.pem'
    subprocess.run([
        'openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes',
        '-keyout', key, '-out', cert, '-days', '1',
        '-subj', '/CN=127.0.0.1',
    ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(certfile=cert, keyfile=key)
    return ctx


require_container()
import harness
harness.BIN = sys.argv[1]

origin_srv = ThreadedTCP(('127.0.0.1', ORIGIN_PORT), OriginHandler)
primary_srv = ThreadedTCP(('127.0.0.1', PRIMARY_PORT), PrimaryProxyHandler)
chain_srv = TLSChainProxyServer(('127.0.0.1', CHAIN_PORT), ChainProxyHandler, make_self_signed_context())
for s in (origin_srv, primary_srv, chain_srv):
    threading.Thread(target=s.serve_forever, daemon=True).start()

try:
    cli('init')
    rules([])
    cli('http-proxy', 'set', input=json.dumps({'enabled': True, 'port': 17894, 'auth': 'none', 'username': ''}))
    cli('start')

    # Configure primary proxy
    cli('egress', 'proxy', '--type', 'http', '--host', '127.0.0.1', '--port', str(PRIMARY_PORT))

    # Add chained HTTPS+TLS+Auth node via ergonomic CLI
    cli(
        'egress', 'upstreams', 'add',
        '--name', 'cc',
        '--type', 'https',
        '--host', '127.0.0.1',
        '--port', str(CHAIN_PORT),
        '--skip-cert-verify',
        '--username', 'audituser',
        '--password', 'auditpass',
        '--via', 'proxy',
    )
    listed = json.loads(cli('egress', 'upstreams', 'list', '--json').stdout)
    check('CLI upstreams add + list JSON', len(listed) == 1 and listed[0]['name'] == 'cc' and listed[0]['tls'] and listed[0]['password_set'] and listed[0]['via'] == 'proxy')

    status_text = cli('status').stdout
    check('CLI status text shows chained upstream', '链式/扩展出口' in status_text and 'cc' in status_text)

    # Configure split rules: ai.invalid -> proxy:cc, video.invalid -> proxy
    rules([
        {'type': 'domain-suffix', 'value': 'ai.invalid', 'action': 'proxy:cc', 'group': 'AI'},
        {'type': 'domain-suffix', 'value': 'video.invalid', 'action': 'proxy', 'group': 'Video'},
    ])
    time.sleep(0.3)

    # 1) Video traffic goes ONLY through primary proxy
    p0, c0 = len(primary_hits), len(chain_hits)
    r_video = curl(f'http://video.invalid:{ORIGIN_PORT}/')
    check('video domain uses primary proxy only',
          r_video.stdout == 'linux-chained-origin-ok'
          and any(f'video.invalid:{ORIGIN_PORT}' in h for h in primary_hits[p0:])
          and len(chain_hits) == c0)

    # 2) AI traffic goes through 2-hop chain: primary -> TLS+Auth cc -> origin
    p1, c1 = len(primary_hits), len(chain_hits)
    r_ai = curl(f'http://ai.invalid:{ORIGIN_PORT}/')
    check('AI domain uses 2-hop TLS+Auth chained proxy',
          r_ai.stdout == 'linux-chained-origin-ok'
          and any(f'127.0.0.1:{CHAIN_PORT}' in h for h in primary_hits[p1:])
          and any(f'ai.invalid:{ORIGIN_PORT}' in h for h in chain_hits[c1:]))

    stats = api('stats')
    recent = stats['relay']['recent'] + stats['relay']['active']
    ai_conns = [x for x in recent if x.get('dst_host') == 'ai.invalid']
    check('stats labels chained endpoint cc',
          any(x.get('via_proxy') and not x.get('fallback') and f'cc · 127.0.0.1:{CHAIN_PORT}' == x.get('proxy_endpoint') for x in ai_conns))

    # 3) Kill chained node -> AI traffic automatically degrades to primary proxy!
    chain_srv.shutdown()
    chain_srv.server_close()
    time.sleep(0.2)

    p2, c2 = len(primary_hits), len(chain_hits)
    r_fb = curl(f'http://ai.invalid:{ORIGIN_PORT}/')
    check('dead chained node falls back to primary proxy',
          r_fb.stdout == 'linux-chained-origin-ok'
          and any(f'ai.invalid:{ORIGIN_PORT}' in h for h in primary_hits[p2:])
          and len(chain_hits) == c2)

    stats2 = api('stats')
    recent2 = stats2['relay']['recent'] + stats2['relay']['active']
    fb_conns = [x for x in recent2 if x.get('dst_host') == 'ai.invalid' and x.get('fallback')]
    check('stats records fallback=true to primary proxy endpoint',
          any(x.get('via_proxy') and x.get('proxy_endpoint') == f'127.0.0.1:{PRIMARY_PORT}' for x in fb_conns))

    # 4) Remove protection while referenced, then remove after clearing rules
    rm_blocked = cli('egress', 'upstreams', 'remove', 'cc', ok=False)
    check('CLI blocks deleting referenced upstream', rm_blocked.returncode != 0)
    rules([])
    cli('egress', 'upstreams', 'remove', 'cc')
    check('CLI removes unreferenced upstream', json.loads(cli('egress', 'upstreams', 'list', '--json').stdout) == [])

    cli('stop')
    check('no daemon panic', 'panic' not in pathlib.Path('/root/.config/lan-proxy-gateway/gateway.log').read_text())
    print('RESULT', len(checks), 'checks passed', flush=True)
except Exception:
    log = pathlib.Path('/root/.config/lan-proxy-gateway/gateway.log')
    if log.exists():
        print('DAEMON LOG', log.read_text()[-8000:], flush=True)
    raise
finally:
    cli('stop', ok=False)
