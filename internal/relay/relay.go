package relay

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/netip"
	"strconv"
	"sync"
	"sync/atomic"
	"time"
)

const missingFakeIPLogInterval = time.Minute

// Options configures the transparent relay server.
type Options struct {
	ListenAddr string // e.g. ":17892"
	OrigDST    OrigDSTResolver
	Tracker    *Tracker
	// Dialer is the initial egress; swap live with SetDialer.
	Dialer   Dialer
	ViaProxy bool
	// FakeIPRange/LookupFakeIP enable fake-ip → domain resolution so the
	// egress proxy receives domain names instead of IPs. Optional.
	FakeIPRange  *netip.Prefix
	LookupFakeIP func(netip.Addr) (string, bool)
	// LookupRealIP labels telemetry for recently forwarded DNS answers. It
	// never changes the address passed to the egress dialer.
	LookupRealIP func(netip.Addr) (string, bool)
	// OnFallbackSuccess fires when a default-proxy connection whose proxy dial
	// failed was retried directly and succeeded. Optional; used for route
	// auto-learning.
	OnFallbackSuccess      func(host string)
	OnProxyFallbackSuccess func(host string)
	ResponsePolicy         func() ResponsePolicy
	Logger                 *slog.Logger
}

// Server accepts transparently redirected TCP connections and relays them
// through the configured egress dialer.
type Server struct {
	responseMu     sync.Mutex
	responses      map[string]responseState
	responsePolicy func() ResponsePolicy
	origDST        OrigDSTResolver
	tracker        *Tracker
	logger         *slog.Logger

	listenAddr      atomic.Value // string
	dialer          atomic.Pointer[dialerHolder]
	viaProxy        atomic.Bool
	proxyFailAction atomic.Value // string: "direct" | "reject" | "keep-proxy"
	routing         atomic.Pointer[routingPolicy]

	fakeRange     atomic.Pointer[netip.Prefix]
	fakeLookup    atomic.Value // func(netip.Addr) (string, bool)
	realLookup    atomic.Value // func(netip.Addr) (string, bool)
	foreignFakeIP atomic.Value // func(netip.Addr) bool
	missingMu     sync.Mutex
	missingLog    map[netip.Addr]time.Time

	onProxyFallbackSuccess func(string)
	onFallbackSuccess      atomic.Value // func(string)
	health                 *proxyHealth
	deviceHealth           *deviceHealth
	monitor                *egressMonitor

	mu   sync.Mutex
	ln   *net.TCPListener
	done chan struct{}
}

// dialerHolder gives atomic.Pointer a stable concrete type while allowing the
// contained interface to hold different dialer implementations.
type dialerHolder struct {
	dialer Dialer
}

func New(opts Options) *Server {
	s := &Server{
		responsePolicy:         opts.ResponsePolicy,
		origDST:                opts.OrigDST,
		onProxyFallbackSuccess: opts.OnProxyFallbackSuccess,
		tracker:                opts.Tracker,
		logger:                 opts.Logger,
		done:                   make(chan struct{}),
		missingLog:             make(map[netip.Addr]time.Time),
		health:                 newProxyHealth(),
		deviceHealth:           newDeviceHealth(),
	}
	s.monitor = newEgressMonitor(s.health)
	if s.tracker == nil {
		s.tracker = NewTracker()
	}
	if s.logger == nil {
		s.logger = slog.Default()
	}
	addr := opts.ListenAddr
	if addr == "" {
		addr = ":17892"
	}
	s.listenAddr.Store(addr)
	if opts.Dialer != nil {
		s.dialer.Store(&dialerHolder{dialer: opts.Dialer})
	}
	s.viaProxy.Store(opts.ViaProxy)
	if opts.FakeIPRange != nil && opts.LookupFakeIP != nil {
		s.fakeRange.Store(opts.FakeIPRange)
		s.fakeLookup.Store(opts.LookupFakeIP)
	}
	if opts.LookupRealIP != nil {
		s.realLookup.Store(opts.LookupRealIP)
	}
	if opts.OnFallbackSuccess != nil {
		s.onFallbackSuccess.Store(opts.OnFallbackSuccess)
	}
	return s
}

// SetRealIPLookup installs an optional DNS observation lookup used only for
// connection labels and service aggregation.
func (s *Server) SetRealIPLookup(lookup func(netip.Addr) (string, bool)) {
	if lookup != nil {
		s.realLookup.Store(lookup)
	}
}

// SetForeignFakeIPCheck installs a predicate reporting whether an unmapped
// address inside fakeRange is owned by a host TUN proxy (e.g. Clash Verge TUN).
// When true, the relay passes the address through instead of dropping it.
func (s *Server) SetForeignFakeIPCheck(check func(netip.Addr) bool) {
	if check == nil {
		s.foreignFakeIP.Store(func(netip.Addr) bool { return false })
		return
	}
	s.foreignFakeIP.Store(check)
}

// SetProxyFailAction sets the behavior when the upstream proxy fails.
// One of "direct" (fallback, default), "reject" (fail-closed), "keep-proxy" (no fallback).
func (s *Server) SetProxyFailAction(action string) {
	s.proxyFailAction.Store(action)
}

// ProxyFailAction reports the policy currently installed in the relay.
func (s *Server) ProxyFailAction() string {
	action, _ := s.proxyFailAction.Load().(string)
	if action == "" {
		return "direct"
	}
	return action
}

func (s *Server) proxyFailoverAllowed() bool {
	action, _ := s.proxyFailAction.Load().(string)
	return action == "" || action == "direct"
}

// ReportProxyProbe updates the global outage monitor with the latest
// end-to-end upstream proxy health probe result.
func (s *Server) ReportProxyProbe(ok bool) {
	s.monitor.reportProxyProbe(ok)
}

// SetDialer swaps the egress dialer live (direct ↔ proxy switch).
// Existing connections are unaffected.
func (s *Server) SetDialer(d Dialer, viaProxy bool) {
	s.dialer.Store(&dialerHolder{dialer: d})
	s.viaProxy.Store(viaProxy)
}

// SetEgressProbe arms the global outage monitor with the proxy address and
// dialer so it can probe the upstream port and run per-host recovery probes.
func (s *Server) SetEgressProbe(addr string, proxyDialer Dialer) {
	s.monitor.setProxy(addr, proxyDialer)
}

// StartEgressMonitor runs the port-probe and per-host recovery loop until
// ctx is cancelled. onRecovered fires when a host's proxy-recovery probe
// succeeds, so the caller can remove any learned direct rule.
func (s *Server) StartEgressMonitor(ctx context.Context, onRecovered func(string)) {
	go s.monitor.runLoop(ctx, func() []string { return s.health.probeDue(time.Now()) }, onRecovered)
}

// EgressHealth returns a snapshot of the global outage state, the action
// timeline and alerted fixed-direct hosts.
func (s *Server) EgressHealth() EgressSnapshot {
	return s.monitor.snapshot()
}

// DeviceAdaptiveHealth reports per-device failure aggregation and temporary
// direct-mode circuit breakers.
func (s *Server) DeviceAdaptiveHealth() DeviceAdaptiveSnapshot {
	return s.deviceHealth.snapshot(time.Now())
}

// SetRouting atomically replaces the domain routing policy for new connections.
func (s *Server) SetRouting(defaultAction string, direct, proxy Dialer, rules []RouteRule) {
	s.routing.Store(BuildRoutingPolicy(defaultAction, direct, proxy, rules))
}

// SetRoutingWithNamed atomically replaces the routing policy including named
// secondary/chained proxy dialers.
func (s *Server) SetRoutingWithNamed(defaultAction string, direct, proxy Dialer, named map[string]NamedDialer, rules []RouteRule) {
	s.routing.Store(BuildRoutingPolicyWithNamed(defaultAction, direct, proxy, named, rules))
}

// SetFakeIP installs (or with nil prefix, removes) fake-ip domain lookup.
func (s *Server) SetFakeIP(prefix *netip.Prefix, lookup func(netip.Addr) (string, bool)) {
	if prefix == nil || lookup == nil {
		s.fakeRange.Store(nil)
		return
	}
	s.fakeRange.Store(prefix)
	s.fakeLookup.Store(lookup)
}

// Addr reports the bound address once ListenAndServe is running.
func (s *Server) Addr() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ln == nil {
		return ""
	}
	return s.ln.Addr().String()
}

// Tracker exposes the connection tracker for stats.
func (s *Server) Tracker() *Tracker { return s.tracker }

// ListenAndServe blocks until ctx is cancelled or the listener fails.
func (s *Server) ListenAndServe(ctx context.Context) error {
	laddr, _ := net.ResolveTCPAddr("tcp4", s.listenAddr.Load().(string))
	ln, err := net.ListenTCP("tcp4", laddr)
	if err != nil {
		return err
	}
	s.mu.Lock()
	s.ln = ln
	s.mu.Unlock()

	go func() {
		select {
		case <-ctx.Done():
			_ = ln.Close()
		case <-s.done:
		}
	}()
	s.logger.Info("透明转发已启动", "listen", ln.Addr().String())

	var backoff time.Duration
	for {
		conn, err := ln.AcceptTCP()
		if err != nil {
			select {
			case <-ctx.Done():
				return nil
			default:
			}
			if errors.Is(err, net.ErrClosed) {
				return nil
			}
			var ne net.Error
			if errors.As(err, &ne) && ne.Timeout() {
				if backoff == 0 {
					backoff = 5 * time.Millisecond
				} else {
					backoff *= 2
				}
				if backoff > time.Second {
					backoff = time.Second
				}
				time.Sleep(backoff)
				continue
			}
			return err
		}
		backoff = 0
		go s.handle(conn)
	}
}

// Close stops the listener.
func (s *Server) Close() error {
	select {
	case <-s.done:
	default:
		close(s.done)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ln != nil {
		return s.ln.Close()
	}
	return nil
}

func (s *Server) handle(client *net.TCPConn) {
	defer client.Close()
	_ = client.SetKeepAlive(true)
	_ = client.SetKeepAlivePeriod(60 * time.Second)

	orig, err := s.origDST.Resolve(client)
	if err != nil {
		s.logger.Warn("无法恢复原始目标，断开连接", "src", client.RemoteAddr(), "err", err)
		return
	}
	s.logger.Debug("接受连接", "src", client.RemoteAddr(), "orig", orig)

	host := orig.Addr().String()
	dstIP := orig.Addr()
	if prefix := s.fakeRange.Load(); prefix != nil && prefix.Contains(orig.Addr()) {
		lookup, _ := s.fakeLookup.Load().(func(netip.Addr) (string, bool))
		domain, ok := lookup(orig.Addr())
		if !ok {
			// When a host TUN proxy (e.g. Clash Verge / Mihomo TUN) hijacks
			// upstream DNS on port 53 and answers with its own 198.18.x.x
			// fake-IP for a domain we forwarded (such as captive.apple.com),
			// our DNS server still recorded IP -> domain in realLookup.
			if realLookup, _ := s.realLookup.Load().(func(netip.Addr) (string, bool)); realLookup != nil {
				if realDomain, rok := realLookup(orig.Addr()); rok {
					domain = realDomain
					ok = true
					s.logger.Debug("fake-ip 网段命中上游解析反查（兼容宿主机 TUN）",
						"src", client.RemoteAddr(), "ip", orig.Addr(), "domain", domain)
				}
			}
		}
		if !ok {
			// If a host TUN interface currently overlaps this fake-IP range,
			// the client may hold a fake-IP issued directly by the host TUN
			// proxy; pass it through so the upstream proxy / TUN can resolve it.
			if check, _ := s.foreignFakeIP.Load().(func(netip.Addr) bool); check != nil && check(orig.Addr()) {
				s.logger.Debug("fake-ip 属于宿主机 TUN 路由，透传转发",
					"src", client.RemoteAddr(), "ip", orig.Addr())
			} else {
				if s.shouldLogMissingFakeIP(orig.Addr(), time.Now()) {
					s.logger.Warn("fake-ip 映射缺失，断开连接(设备应重新解析 DNS)",
						"src", client.RemoteAddr(), "fake_ip", orig.Addr())
				}
				return
			}
		} else {
			host = domain
			dstIP = netip.Addr{}
			s.logger.Debug("fake-ip 反查", "src", client.RemoteAddr(), "fake_ip", orig.Addr(), "domain", domain)
		}
	}
	routeHost := host
	if ip, err := netip.ParseAddr(host); err == nil {
		if lookup, _ := s.realLookup.Load().(func(netip.Addr) (string, bool)); lookup != nil {
			if domain, ok := lookup(ip); ok {
				routeHost = domain
			}
		}
	}

	srcIP := ""
	if ta, ok := client.RemoteAddr().(*net.TCPAddr); ok {
		srcIP = ta.IP.String()
	}

	var dialer Dialer
	viaProxy := s.viaProxy.Load()
	rejected := false
	matchedRule := false
	upstreamName := ""
	proxyEndpoint := ""
	var fallbackDialer Dialer
	chainFallbackToProxy := false
	deviceOverride := false
	var policy *routingPolicy
	if policy = s.routing.Load(); policy != nil {
		dec := policy.selectRoute(srcIP, routeHost, dstIP)
		dialer, viaProxy, rejected, matchedRule = dec.dialer, dec.viaProxy, dec.rejected, dec.matchedRule
		upstreamName, proxyEndpoint = dec.upstreamName, dec.proxyEndpoint
		// src-ip device override fixes the egress; skip all fallback/health.
		deviceOverride = matchedRule && srcIP != "" && policy.matchType(srcIP, routeHost, dstIP) == "src-ip"
		if upstreamName != "" && policy.proxy != nil {
			// Named/chained upstream degrades to the primary proxy if the secondary
			// node is unreachable, instead of failing hard or leaking to direct.
			fallbackDialer = policy.proxy
			chainFallbackToProxy = true
		}
		// 默认出口是代理且未命中显式规则时，根据 proxy_failure 策略决定回退行为。
		failAction, _ := s.proxyFailAction.Load().(string)
		if viaProxy && !matchedRule && !deviceOverride && upstreamName == "" && policy.direct != nil {
			switch failAction {
			case "reject":
				// fail-closed: 代理失败则拒绝连接，不回退直连
			case "keep-proxy":
				// keep-proxy: 只走代理，不回退
			default: // "direct" 或空值
				fallbackDialer = policy.direct
			}
		}
	} else if holder := s.dialer.Load(); holder != nil {
		dialer = holder.dialer
	}
	if rejected {
		s.logger.Info("连接被路由规则拒绝", "src", client.RemoteAddr(), "target", host)
		s.tracker.RecordRejected(srcIP, routeHost, int(orig.Port()))
		return
	}
	if dialer == nil {
		s.logger.Error("未配置出口 dialer", "src", client.RemoteAddr())
		return
	}

	// Global proxy outage failover: when health monitoring marks the upstream
	// proxy down and proxy_failure.action allows direct failover, route all
	// non-rejected primary-proxy traffic directly (never silently leak explicit
	// named/chained proxy rules to direct).
	proxyOutageDirect := s.monitor.isDown() && s.proxyFailoverAllowed() && policy != nil && policy.direct != nil
	if proxyOutageDirect && viaProxy && upstreamName == "" {
		dialer = policy.direct
		fallbackDialer = nil
		viaProxy = false
		s.logger.Debug("上游代理健康异常，全局切换直连", "src", client.RemoteAddr(), "target", host)
	}

	// Unknown destinations in permissive proxy mode start directly.
	directFirst := !proxyOutageDirect && s.preferDirect(viaProxy, matchedRule, policy)
	if directFirst {
		dialer, fallbackDialer, viaProxy = policy.direct, policy.proxy, false
	}
	// Legacy recovery applies only to primary proxy-first connections.
	eligible := fallbackDialer != nil && !directFirst && !chainFallbackToProxy
	adaptiveEligible := eligible && policy != nil && !deviceOverride && viaProxy && policy.direct != nil
	if adaptiveEligible && s.deviceHealth.directDecision(srcIP, time.Now()) {
		dialer = policy.direct
		fallbackDialer = nil
		eligible = false
		viaProxy = false
		s.logger.Debug("设备处于临时直连保护", "src", client.RemoteAddr(), "target", host)
	}
	if eligible && s.monitor.isDown() {
		dialer = fallbackDialer
		fallbackDialer = nil
		viaProxy = false
		s.logger.Debug("代理端口异常，全局直连", "src", client.RemoteAddr(), "target", host)
	}

	// 直连测试窗口内先试直连，代理降级为兜底。
	directTest := false
	now := time.Now()
	if eligible && s.health.directDecision(routeHost, now) {
		dialer, fallbackDialer = fallbackDialer, dialer
		viaProxy = false
		directTest = true
		s.logger.Debug("直连测试窗口，优先直连", "src", client.RemoteAddr(), "target", host)
	}

	target := net.JoinHostPort(host, strconv.Itoa(int(orig.Port())))
	responseBudget, allowResponseProxy := s.responsePlan(routeHost, time.Now())
	dialBudget := 15 * time.Second
	if directFirst {
		dialBudget = responseBudget
	}
	dialStarted := time.Now()
	dialCtx, dialCancel := context.WithTimeout(context.Background(), dialBudget)
	upstream, err := dialer.DialContext(dialCtx, "tcp", target)
	dialCancel()
	remainingResponseBudget := responseBudget - time.Since(dialStarted)
	if remainingResponseBudget <= 0 {
		remainingResponseBudget = time.Nanosecond
	}
	learnedProxy := false
	fellBack := false
	if err != nil && fallbackDialer != nil && (!directFirst || allowResponseProxy) {
		firstErr := err
		if chainFallbackToProxy {
			s.logger.Info("链式代理节点拨号失败，降级到主代理", "src", client.RemoteAddr(), "target", target, "upstream", upstreamName, "err", firstErr)
		} else if directTest || directFirst {
			s.logger.Info("直连测试拨号失败，回退代理", "src", client.RemoteAddr(), "target", target, "err", firstErr)
		} else {
			s.logger.Info("代理拨号失败，尝试直连回退", "src", client.RemoteAddr(), "target", target, "err", firstErr)
			if eligible {
				s.health.recordFailure(routeHost, time.Now())
			}
		}
		fallbackTarget := target
		fallbackTimeout := s.currentResponsePolicy().ProxyWait
		if chainFallbackToProxy {
			fallbackTimeout = 15 * time.Second
			viaProxy = true
		} else if directFirst {
			// Preserve the observed domain for remote proxy resolution.
			fallbackTarget = net.JoinHostPort(routeHost, strconv.Itoa(int(orig.Port())))
			viaProxy = true
		}
		fallbackCtx, fallbackCancel := context.WithTimeout(context.Background(), fallbackTimeout)
		upstream, err = fallbackDialer.DialContext(fallbackCtx, "tcp", fallbackTarget)
		fallbackCancel()
		if directFirst && err != nil {
			s.responseResult(routeHost, true, false, time.Now())
		}
		if err == nil {
			if chainFallbackToProxy {
				fellBack = true
				viaProxy = true
				proxyEndpoint = ""
			} else if directTest || directFirst {
				learnedProxy = directFirst
				viaProxy = true
				directTest = false
			} else {
				fellBack = true
				viaProxy = false
				// Device adaptive: only count when proxy failed but direct
				// succeeded — proof that egress is the problem for this device.
				if adaptiveEligible {
					s.recordDeviceProxyFailure(srcIP, routeHost)
				}
			}
		} else {
			s.logger.Warn("回退出口也失败", "src", client.RemoteAddr(), "target", target, "err", err)
			err = firstErr
		}
	} else if err != nil && viaProxy && eligible {
		s.health.recordFailure(routeHost, time.Now())
	}
	if err != nil {
		s.logger.Warn("出口拨号失败", "src", client.RemoteAddr(), "target", target, "err", err)
		s.tracker.RecordDialFailure(srcIP, routeHost, int(orig.Port()), viaProxy, classifyDialError(err, viaProxy))
		return
	}
	if learnedProxy {
		upstream = s.watchProxyResponse(upstream, routeHost)
	}
	defer upstream.Close()
	s.logger.Debug("出口已建立", "src", client.RemoteAddr(), "target", target, "via_proxy", viaProxy, "fallback", fellBack)
	if uc, ok := upstream.(*net.TCPConn); ok {
		_ = uc.SetNoDelay(true)
	}

	observedHost := routeHost
	endpoint := upstream.RemoteAddr().String()
	if viaProxy && proxyEndpoint != "" {
		endpoint = proxyEndpoint
	}
	tc := s.tracker.OpenWithEgress(srcIP, observedHost, int(orig.Port()), viaProxy, "tcp", endpoint)
	if fellBack || directTest || learnedProxy {
		tc.MarkFallback()
	}
	defer tc.Close()

	if directFirst && !learnedProxy {
		upstream = s.watchDirectResponse(upstream, routeHost, net.JoinHostPort(routeHost, strconv.Itoa(int(orig.Port()))), policy.proxy, tc, remainingResponseBudget, allowResponseProxy)
		defer upstream.Close()
	}
	pipe(client, upstream, tc)

	if eligible {
		switch {
		case viaProxy:
			if tc.Up() > 0 && tc.Down() == 0 {
				s.health.recordFailure(routeHost, time.Now())
			} else if tc.Down() > 0 {
				s.health.recordProxyOK(routeHost, time.Now())
			}
		case directTest || fellBack:
			if tc.Down() > 0 {
				s.health.recordDirectOK(routeHost, time.Now())
				s.notifyFallbackSuccess(routeHost)
			}
		}
	}
	// Device adaptive: successful proxy traffic clears the failure candidate.
	if adaptiveEligible && viaProxy && tc.Down() > 0 {
		s.deviceHealth.recordProxyOK(srcIP, routeHost, time.Now())
	}
}

func (s *Server) recordDeviceProxyFailure(device, host string) bool {
	if !s.deviceHealth.recordProxyFailure(device, host, time.Now()) {
		return false
	}
	text := fmt.Sprintf("设备 %s 短时间内多个目标代理失败，已临时切换直连 %d 分钟", device, int(deviceDirectFor/time.Minute))
	s.monitor.recordAction(text)
	s.logger.Warn("触发设备临时直连保护", "device", device, "host", host,
		"threshold", deviceFailThreshold, "window", deviceFailWindow, "until", time.Now().Add(deviceDirectFor))
	return true
}

func dialTarget(d Dialer, target string) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	return d.DialContext(ctx, "tcp", target)
}

// notifyFallbackSuccess reports a successful proxy→direct fallback for domain
// targets only; IP literals carry no reusable routing signal.
func (s *Server) notifyFallbackSuccess(host string) {
	cb, _ := s.onFallbackSuccess.Load().(func(string))
	if cb == nil {
		return
	}
	if _, err := netip.ParseAddr(host); err == nil {
		return
	}
	// 学习器要做持久化和配置写入，不能阻塞转发链路
	go cb(host)
}

func (s *Server) shouldLogMissingFakeIP(ip netip.Addr, now time.Time) bool {
	s.missingMu.Lock()
	defer s.missingMu.Unlock()
	if last, ok := s.missingLog[ip]; ok && now.Sub(last) < missingFakeIPLogInterval {
		return false
	}
	if len(s.missingLog) >= 4096 {
		cutoff := now.Add(-missingFakeIPLogInterval)
		for addr, last := range s.missingLog {
			if last.Before(cutoff) {
				delete(s.missingLog, addr)
			}
		}
		if len(s.missingLog) >= 4096 {
			clear(s.missingLog)
		}
	}
	s.missingLog[ip] = now
	return true
}
