package relay

import (
	"context"
	"net"
	"sync"
	"sync/atomic"
	"time"
)

// egressMonitor watches the upstream proxy port and end-to-end proxy health
// probes, recording a global outage flag. When down and proxy_failure.action is
// "direct", the relay fails over proxy-routed traffic to direct (reject rules
// still apply). The monitor also runs the per-host proxy-recovery probe loop.
const proxyProbeFailThreshold = 2

type egressMonitor struct {
	health     *proxyHealth
	dialer     atomic.Pointer[dialerHolder] // Dialer for probes
	addr       atomic.Value                 // string "host:port"
	down       atomic.Bool
	portDown   atomic.Bool
	probeDown  atomic.Bool
	probeFails int
	since      time.Time
	actionsMu  sync.Mutex
	actions    []EgressAction
	logger     atomic.Pointer[func(string, ...any)]
}

type EgressAction struct {
	At   time.Time `json:"at"`
	Text string    `json:"text"`
}

func newEgressMonitor(ph *proxyHealth) *egressMonitor {
	return &egressMonitor{health: ph}
}

func (m *egressMonitor) setProxy(addr string, d Dialer) {
	prev, _ := m.addr.Load().(string)
	m.addr.Store(addr)
	if d != nil {
		m.dialer.Store(&dialerHolder{dialer: d})
	}
	if addr == "" {
		m.actionsMu.Lock()
		m.portDown.Store(false)
		m.probeDown.Store(false)
		m.probeFails = 0
		m.down.Store(false)
		m.actionsMu.Unlock()
	} else if addr != prev {
		m.actionsMu.Lock()
		m.probeFails = 0
		m.actionsMu.Unlock()
	}
}

func (m *egressMonitor) isDown() bool { return m.down.Load() }

// reportProxyProbe feeds end-to-end proxy health probe outcomes into the
// global outage circuit breaker. Consecutive failures trip probeDown so a
// dead upstream node/subscription fails over to direct even while the local
// proxy port stays open; a single successful probe clears probeDown.
func (m *egressMonitor) reportProxyProbe(ok bool) {
	m.actionsMu.Lock()
	defer m.actionsMu.Unlock()
	if ok {
		m.probeFails = 0
		m.probeDown.Store(false)
		if m.down.Load() && !m.portDown.Load() {
			m.down.Store(false)
			m.recordActionLocked("上游代理健康探测已恢复")
		}
		return
	}
	m.probeFails++
	if m.probeFails < proxyProbeFailThreshold {
		return
	}
	m.probeDown.Store(true)
	if !m.down.Load() {
		m.since = time.Now()
		m.down.Store(true)
		m.recordActionLocked("上游代理健康探测连续失败")
	}
}

func (m *egressMonitor) updatePortStatus(ok bool) {
	m.actionsMu.Lock()
	defer m.actionsMu.Unlock()
	m.portDown.Store(!ok)
	if ok {
		if m.down.Load() && !m.probeDown.Load() {
			m.down.Store(false)
			m.recordActionLocked("代理端口已恢复")
		}
		return
	}
	if !m.down.Load() {
		m.since = time.Now()
		m.down.Store(true)
		m.recordActionLocked("代理端口不可用")
	}
}

func (m *egressMonitor) snapshot() EgressSnapshot {
	var actions []EgressAction
	m.actionsMu.Lock()
	actions = append(actions, m.actions...)
	down := m.down.Load()
	var since time.Time
	if down {
		since = m.since
	}
	m.actionsMu.Unlock()
	return EgressSnapshot{
		ProxyDown: down,
		Since:     since,
		Actions:   actions,
		Alerts:    m.health.alertedHosts(time.Now()),
	}
}

func (m *egressMonitor) recordAction(text string) {
	m.actionsMu.Lock()
	defer m.actionsMu.Unlock()
	m.recordActionLocked(text)
}

func (m *egressMonitor) recordActionLocked(text string) {
	const max = 20
	m.actions = append(m.actions, EgressAction{At: time.Now(), Text: text})
	if len(m.actions) > max {
		m.actions = m.actions[len(m.actions)-max:]
	}
}

// probePort TCP-dials the configured proxy address to decide liveness.
func (m *egressMonitor) probePort(ctx context.Context) bool {
	addr, _ := m.addr.Load().(string)
	if addr == "" {
		return true
	}
	d := net.Dialer{Timeout: 3 * time.Second}
	c, err := d.DialContext(ctx, "tcp", addr)
	if err != nil {
		return false
	}
	c.Close()
	return true
}

// Check local proxy availability promptly, independently of potentially slow
// per-host recovery probes. One unreachable host must not delay port recovery.
func (m *egressMonitor) runLoop(ctx context.Context, probeHosts func() []string, onRecovered func(string)) {
	m.runLoopWithIntervals(ctx, probeHosts, onRecovered, 5*time.Second, probeInterval)
}

func (m *egressMonitor) runLoopWithIntervals(ctx context.Context, probeHosts func() []string, onRecovered func(string), portInterval, hostInterval time.Duration) {
	ctx, cancel := context.WithCancel(ctx)
	hostDone := make(chan struct{})
	go func() {
		defer close(hostDone)
		m.runHostProbes(ctx, probeHosts, onRecovered, hostInterval)
	}()
	defer func() { cancel(); <-hostDone }()
	ticker := time.NewTicker(portInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			ok := m.probePort(ctx)
			if ctx.Err() != nil {
				return
			}
			m.updatePortStatus(ok)
		}
	}
}

func (m *egressMonitor) runHostProbes(ctx context.Context, probeHosts func() []string, onRecovered func(string), interval time.Duration) {
	probeTicker := time.NewTicker(interval)
	defer probeTicker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-probeTicker.C:
			for _, host := range probeHosts() {
				if ctx.Err() != nil {
					return
				}
				m.probeHostRecovery(ctx, host, onRecovered)
			}
		}
	}
}

// probeHostRecovery dials host:443 through the proxy; on success the host
// returns to proxy egress (and any learned direct rule is removed by the
// onRecovered callback).
func (m *egressMonitor) probeHostRecovery(ctx context.Context, host string, onRecovered func(string)) {
	holder := m.dialer.Load()
	if holder == nil || holder.dialer == nil {
		return
	}
	target := net.JoinHostPort(host, probeHost)
	dctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	c, err := holder.dialer.DialContext(dctx, "tcp", target)
	if err != nil {
		m.health.markProbeFail(host, time.Now())
		return
	}
	c.Close()
	if m.health.markProbeOK(host, time.Now()) {
		m.health.markFast(host)
		if onRecovered != nil {
			onRecovered(host)
		}
	}
}

type EgressSnapshot struct {
	ProxyDown bool           `json:"proxy_down"`
	Since     time.Time      `json:"since,omitempty"`
	Actions   []EgressAction `json:"actions,omitempty"`
	Alerts    []string       `json:"alerts,omitempty"`
}
