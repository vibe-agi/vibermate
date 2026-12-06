package egressnetwork

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"net"
	"strings"
	"time"
)

const (
	// DefaultProbeTarget is the fixed AI host used to verify exit reachability.
	// The probe performs only a TCP dial and TLS handshake, sending no HTTP
	// request content and no credentials.
	DefaultProbeTarget  = "api.anthropic.com:443"
	DefaultProbeTimeout = 10 * time.Second
)

// ProbeResult reports the sanitized outcome of a TCP+TLS handshake probe
// through an exit policy.
type ProbeResult struct {
	OK         bool
	LatencyMs  int64
	ErrorClass string
}

// WithVLESS returns a shallow clone of the builder using connector for VLESS
// dials, leaving the shared builder immutable.
func (builder *Builder) WithVLESS(connector VLESSConnector) *Builder {
	if builder == nil {
		return nil
	}
	clone := *builder
	clone.vless = connector
	return &clone
}

// ProbeTLS verifies that a TCP connection and TLS handshake to target succeed
// through policy (including its configured DNS resolver and DirectDomains).
// No application bytes or credentials are ever sent.
func (builder *Builder) ProbeTLS(
	ctx context.Context,
	policy Policy,
	target string,
) (ProbeResult, error) {
	if builder == nil || ctx == nil {
		return ProbeResult{}, errors.New("traffic egress dialer builder is unavailable")
	}
	if target == "" {
		target = DefaultProbeTarget
	}
	host, _, err := net.SplitHostPort(target)
	if err != nil || host == "" {
		return ProbeResult{}, ErrInvalidPolicy
	}
	normalized, err := policy.Normalize()
	if err != nil {
		return ProbeResult{}, err
	}
	dialer, err := builder.Dialer(normalized)
	if err != nil {
		return ProbeResult{}, err
	}
	probeCtx, cancel := context.WithTimeout(ctx, DefaultProbeTimeout)
	defer cancel()

	started := time.Now()
	conn, err := dialer.DialContext(probeCtx, "tcp", target)
	if err != nil {
		return ProbeResult{OK: false, ErrorClass: classifyProbeDialError(probeCtx, err)}, nil
	}
	defer func() { _ = conn.Close() }()

	tlsCfg := builder.tlsConfig.Clone()
	if tlsCfg == nil {
		tlsCfg = &tls.Config{MinVersion: tls.VersionTLS12}
	}
	tlsCfg.ServerName = host
	tlsConn := tls.Client(conn, tlsCfg)
	if err := tlsConn.HandshakeContext(probeCtx); err != nil {
		_ = tlsConn.Close()
		return ProbeResult{OK: false, ErrorClass: classifyProbeTLSError(probeCtx, err)}, nil
	}
	_ = tlsConn.Close()
	elapsed := time.Since(started).Milliseconds()
	if elapsed < 1 {
		elapsed = 1
	}
	return ProbeResult{OK: true, LatencyMs: elapsed}, nil
}

func classifyProbeDialError(ctx context.Context, err error) string {
	if errors.Is(err, context.DeadlineExceeded) || errors.Is(ctx.Err(), context.DeadlineExceeded) {
		return "connect_timeout"
	}
	var netErr net.Error
	if errors.As(err, &netErr) && netErr.Timeout() {
		return "connect_timeout"
	}
	var dnsErr *net.DNSError
	if errors.As(err, &dnsErr) {
		return "dns_failed"
	}
	msg := strings.ToLower(err.Error())
	if strings.Contains(msg, "resolve traffic egress target") ||
		strings.Contains(msg, "doh") ||
		strings.Contains(msg, "no such host") ||
		strings.Contains(msg, "dns") {
		return "dns_failed"
	}
	if strings.Contains(msg, "vless") && strings.Contains(msg, "unavailable") {
		return "vless_unavailable"
	}
	return "connection_failed"
}

func classifyProbeTLSError(ctx context.Context, err error) string {
	if errors.Is(err, context.DeadlineExceeded) || errors.Is(ctx.Err(), context.DeadlineExceeded) {
		return "connect_timeout"
	}
	var netErr net.Error
	if errors.As(err, &netErr) && netErr.Timeout() {
		return "connect_timeout"
	}
	var certErr x509.UnknownAuthorityError
	var hostErr x509.HostnameError
	var invalidErr x509.CertificateInvalidError
	var recordErr tls.RecordHeaderError
	if errors.As(err, &certErr) || errors.As(err, &hostErr) ||
		errors.As(err, &invalidErr) || errors.As(err, &recordErr) {
		return "tls_handshake_failed"
	}
	return "tls_handshake_failed"
}
