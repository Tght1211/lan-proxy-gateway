package relay

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/base64"
	"fmt"
	"net"
	"net/http"
	"time"
)

// HTTPConnectOptions configures an HTTP/HTTPS CONNECT proxy dialer, including
// optional TLS transport and an outer Forward dialer for chained proxies.
type HTTPConnectOptions struct {
	Addr           string
	Username       string
	Password       string
	TLS            bool
	SkipCertVerify bool
	ServerName     string
	Timeout        time.Duration
	Forward        Dialer
}

// NewHTTPConnectDialer dials targets through an HTTP proxy using the CONNECT
// method. Domain names are passed to the proxy unresolved.
func NewHTTPConnectDialer(addr, username, password string, timeout time.Duration) Dialer {
	return NewHTTPConnectDialerWithOptions(HTTPConnectOptions{
		Addr:     addr,
		Username: username,
		Password: password,
		Timeout:  timeout,
	})
}

// NewHTTPConnectDialerWithOptions builds an HTTP or HTTPS CONNECT proxy dialer
// that can optionally tunnel through an outer Forward dialer.
func NewHTTPConnectDialerWithOptions(opts HTTPConnectOptions) Dialer {
	timeout := opts.Timeout
	if timeout <= 0 {
		timeout = 15 * time.Second
	}
	fwd := opts.Forward
	if fwd == nil {
		fwd = &net.Dialer{Timeout: timeout, KeepAlive: 30 * time.Second}
	}
	return &httpConnectDialer{
		addr:           opts.Addr,
		username:       opts.Username,
		password:       opts.Password,
		tlsEnabled:     opts.TLS,
		skipCertVerify: opts.SkipCertVerify,
		serverName:     opts.ServerName,
		timeout:        timeout,
		forward:        fwd,
	}
}

type httpConnectDialer struct {
	addr           string
	username       string
	password       string
	tlsEnabled     bool
	skipCertVerify bool
	serverName     string
	timeout        time.Duration
	forward        Dialer
}

func (d *httpConnectDialer) DialContext(ctx context.Context, network, addr string) (net.Conn, error) {
	if network != "tcp" && network != "tcp4" {
		return nil, fmt.Errorf("http: 不支持的网络类型 %s", network)
	}
	conn, err := d.forward.DialContext(ctx, "tcp", d.addr)
	if err != nil {
		return nil, fmt.Errorf("http: 连接代理 %s 失败: %w", d.addr, err)
	}
	timeout := d.timeout
	if timeout <= 0 {
		timeout = 15 * time.Second
	}
	finishHandshake := boundHandshake(ctx, conn, timeout)
	defer finishHandshake()

	if d.tlsEnabled {
		serverName := d.serverName
		if serverName == "" {
			if host, _, splitErr := net.SplitHostPort(d.addr); splitErr == nil {
				serverName = host
			}
		}
		tlsConn := tls.Client(conn, &tls.Config{
			ServerName:         serverName,
			InsecureSkipVerify: d.skipCertVerify,
		})
		if err := tlsConn.HandshakeContext(ctx); err != nil {
			conn.Close()
			return nil, fmt.Errorf("https: 代理 %s TLS 握手失败: %w", d.addr, err)
		}
		conn = tlsConn
	}

	req := &http.Request{
		Method: http.MethodConnect,
		Host:   addr,
		Header: http.Header{
			"User-Agent":       []string{"lan-proxy-gateway"},
			"Proxy-Connection": []string{"Keep-Alive"},
		},
	}
	if d.username != "" || d.password != "" {
		cred := base64.StdEncoding.EncodeToString([]byte(d.username + ":" + d.password))
		req.Header.Set("Proxy-Authorization", "Basic "+cred)
	}
	// Request.Write would turn CONNECT into an absolute-URI form; write it manually.
	if _, err := fmt.Fprintf(conn, "CONNECT %s HTTP/1.1\r\nHost: %s\r\n", addr, addr); err != nil {
		conn.Close()
		return nil, fmt.Errorf("http: 发送 CONNECT 失败: %w", err)
	}
	if err := req.Header.Write(conn); err != nil {
		conn.Close()
		return nil, fmt.Errorf("http: 发送 CONNECT 头失败: %w", err)
	}
	if _, err := fmt.Fprintf(conn, "\r\n"); err != nil {
		conn.Close()
		return nil, fmt.Errorf("http: 发送 CONNECT 结束符失败: %w", err)
	}

	br := bufio.NewReader(conn)
	resp, err := http.ReadResponse(br, &http.Request{Method: http.MethodConnect})
	if err != nil {
		conn.Close()
		return nil, fmt.Errorf("http: 读取 CONNECT 响应失败: %w", err)
	}
	if resp.StatusCode/100 != 2 {
		// Close the socket first: draining a rejection body can otherwise block
		// indefinitely when the upstream keeps its response open.
		conn.Close()
		resp.Body.Close()
		return nil, fmt.Errorf("http: 代理拒绝 CONNECT: %s", resp.Status)
	}
	// A successful CONNECT response transitions this socket into the tunnel.
	// Closing resp.Body may close that socket for proxies without an explicit
	// zero-length body, so ownership stays with the connection returned below.
	if err := finishHandshake(); err != nil {
		conn.Close()
		return nil, err
	}
	// The bufio reader may have already buffered bytes belonging to the
	// tunneled stream — they must be drained before the raw conn.
	if br.Buffered() > 0 {
		return &bufferedConn{Conn: conn, r: br}, nil
	}
	return conn, nil
}

// bufferedConn serves bytes buffered in r before reading from the conn.
type bufferedConn struct {
	net.Conn
	r *bufio.Reader
}

func (c *bufferedConn) Read(p []byte) (int, error) {
	return c.r.Read(p)
}

// Preserve TCP half-close through the buffered reader wrapper.
func (c *bufferedConn) CloseWrite() error {
	if half, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return half.CloseWrite()
	}
	return nil
}
