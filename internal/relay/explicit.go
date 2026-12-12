package relay

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"sync"
	"time"
)

// DialExplicit routes an explicit HTTP proxy connection using the current
// device/domain rules. Domains remain unresolved when sent to an upstream proxy.
func (s *Server) DialExplicit(ctx context.Context, srcIP, target string) (net.Conn, error) {
	return s.dialExplicit(ctx, srcIP, target, 15*time.Second)
}

func (s *Server) dialExplicit(ctx context.Context, srcIP, target string, timeout time.Duration) (net.Conn, error) {
	host, port, err := net.SplitHostPort(target)
	if err != nil {
		return nil, err
	}
	n, err := strconv.Atoi(port)
	if err != nil || n < 1 || n > 65535 {
		return nil, fmt.Errorf("invalid destination port")
	}
	ip, _ := netip.ParseAddr(host)
	var d, fallback Dialer
	via := s.viaProxy.Load()
	directFirst := false
	chainFallbackToProxy := false
	upstreamName := ""
	proxyEndpoint := ""
	if policy := s.routing.Load(); policy != nil {
		dec := policy.selectRoute(srcIP, host, ip)
		d, via = dec.dialer, dec.viaProxy
		upstreamName, proxyEndpoint = dec.upstreamName, dec.proxyEndpoint
		if dec.rejected {
			s.tracker.RecordRejected(srcIP, host, n, "http-proxy")
			return nil, fmt.Errorf("connection rejected by routing rule")
		}
		if upstreamName != "" && policy.proxy != nil {
			fallback = policy.proxy
			chainFallbackToProxy = true
		}
		if s.monitor.isDown() && s.proxyFailoverAllowed() && policy.direct != nil {
			if via && upstreamName == "" {
				d, fallback, via = policy.direct, nil, false
			}
		} else {
			action, _ := s.proxyFailAction.Load().(string)
			if via && !dec.matchedRule && upstreamName == "" && (action == "" || action == "direct") {
				directFirst = s.preferDirect(via, dec.matchedRule, policy)
				if directFirst {
					d, fallback, via = policy.direct, policy.proxy, false
				} else {
					fallback = policy.direct
				}
			}
		}
	} else if holder := s.dialer.Load(); holder != nil {
		d = holder.dialer
	}
	if d == nil {
		return nil, fmt.Errorf("no egress configured")
	}
	dial := func(d Dialer, budget time.Duration) (net.Conn, error) {
		dialCtx, cancel := context.WithTimeout(ctx, budget)
		defer cancel()
		return d.DialContext(dialCtx, "tcp", target)
	}
	responseBudget, allowResponseProxy := s.responsePlan(host, time.Now())
	if directFirst && timeout > responseBudget {
		timeout = responseBudget
	}
	dialStarted := time.Now()
	conn, err := dial(d, timeout)
	remainingResponseBudget := responseBudget - time.Since(dialStarted)
	if remainingResponseBudget <= 0 {
		remainingResponseBudget = time.Nanosecond
	}
	fellBack := false
	if err != nil && fallback != nil && ctx.Err() == nil && (!directFirst || allowResponseProxy) {
		if chainFallbackToProxy {
			via = true
		} else {
			via = directFirst
		}
		fallbackBudget := timeout
		if directFirst {
			fallbackBudget = s.currentResponsePolicy().ProxyWait
		}
		conn, err = dial(fallback, fallbackBudget)
		if directFirst && err != nil {
			s.responseResult(host, true, false, time.Now())
		}
		if err == nil {
			fellBack = true
			if chainFallbackToProxy {
				proxyEndpoint = ""
			}
		}
	}
	if err != nil {
		s.tracker.RecordDialFailure(srcIP, host, n, via, classifyDialError(err, via), "http-proxy")
		return nil, err
	}
	if fellBack && directFirst {
		conn = s.watchProxyResponse(conn, host)
	}
	endpoint := conn.RemoteAddr().String()
	if via && proxyEndpoint != "" {
		endpoint = proxyEndpoint
	}
	tracked := s.tracker.OpenWithEgress(srcIP, host, n, via, "tcp", endpoint, "http-proxy")
	if fellBack {
		tracked.MarkFallback()
	}
	if directFirst && !fellBack {
		conn = s.watchDirectResponse(conn, host, target, fallback, tracked, remainingResponseBudget, allowResponseProxy)
	}
	return &explicitConn{Conn: conn, tracked: tracked, onClose: func() {
		if fellBack && !directFirst && !chainFallbackToProxy && tracked.Down() > 0 {
			s.notifyFallbackSuccess(host)
		}
	}}, nil
}

type explicitConn struct {
	net.Conn
	tracked *TrackedConn
	once    sync.Once
	onClose func()
}

func (c *explicitConn) Read(p []byte) (int, error) {
	n, e := c.Conn.Read(p)
	c.tracked.AddDown(int64(n))
	return n, e
}
func (c *explicitConn) Write(p []byte) (int, error) {
	n, e := c.Conn.Write(p)
	c.tracked.AddUp(int64(n))
	return n, e
}
func (c *explicitConn) Close() error {
	err := c.Conn.Close()
	c.once.Do(func() {
		c.tracked.Close()
		if c.onClose != nil {
			c.onClose()
		}
	})
	return err
}
func (c *explicitConn) CloseWrite() error {
	if conn, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return conn.CloseWrite()
	}
	// No half-close support: let the response drain before the owner closes.
	return nil
}
