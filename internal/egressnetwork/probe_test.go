package egressnetwork

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"errors"
	"io"
	"math/big"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"
)

type probeTestNetwork struct {
	addrs     map[string][]netip.Addr
	dnsErr    error
	dialCount atomic.Int32
}

func (n *probeTestNetwork) LookupNetIP(_ context.Context, _ string, host string) ([]netip.Addr, error) {
	if n.dnsErr != nil {
		return nil, n.dnsErr
	}
	if addrs, ok := n.addrs[host]; ok {
		return addrs, nil
	}
	return nil, &net.DNSError{Err: "no such host", Name: host, IsNotFound: true}
}

func (n *probeTestNetwork) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	n.dialCount.Add(1)
	host, port, err := net.SplitHostPort(address)
	if err == nil {
		if addrs, ok := n.addrs[host]; ok && len(addrs) > 0 {
			address = net.JoinHostPort(addrs[0].String(), port)
		}
	}
	var d net.Dialer
	return d.DialContext(ctx, network, address)
}

func startProbeTLSServer(t *testing.T, dnsName string) (net.Listener, *x509.CertPool, *atomic.Int32) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: dnsName},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		DNSNames:     []string{dnsName},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	cert, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	pool := x509.NewCertPool()
	pool.AddCert(cert)
	tlsCfg := &tls.Config{
		MinVersion: tls.VersionTLS12,
		Certificates: []tls.Certificate{{
			Certificate: [][]byte{der},
			PrivateKey:  key,
		}},
	}
	ln, err := tls.Listen("tcp", "127.0.0.1:0", tlsCfg)
	if err != nil {
		t.Fatal(err)
	}
	appBytesRead := &atomic.Int32{}
	go func() {
		for {
			conn, acceptErr := ln.Accept()
			if acceptErr != nil {
				return
			}
			go func(c net.Conn) {
				defer func() { _ = c.Close() }()
				_ = c.SetDeadline(time.Now().Add(2 * time.Second))
				if tc, ok := c.(*tls.Conn); ok {
					if hsErr := tc.Handshake(); hsErr != nil {
						return
					}
				}
				buf := make([]byte, 64)
				n, readErr := c.Read(buf)
				if n > 0 {
					appBytesRead.Add(int32(n))
				}
				if readErr != nil && !errors.Is(readErr, io.EOF) {
					return
				}
			}(conn)
		}
	}()
	t.Cleanup(func() { _ = ln.Close() })
	return ln, pool, appBytesRead
}

func TestProbeTLSHandshakeOnlyAndErrorClasses(t *testing.T) {
	t.Parallel()
	ln, pool, appBytesRead := startProbeTLSServer(t, "probe.example")
	_, port, err := net.SplitHostPort(ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	target := net.JoinHostPort("probe.example", port)
	netFixture := &probeTestNetwork{
		addrs: map[string][]netip.Addr{
			"probe.example": {netip.MustParseAddr("127.0.0.1")},
		},
	}

	builder, err := NewBuilder(BuilderOptions{
		BaseDialer:      netFixture,
		SystemResolver:  netFixture,
		TLSClientConfig: &tls.Config{MinVersion: tls.VersionTLS12, RootCAs: pool},
	})
	if err != nil {
		t.Fatal(err)
	}

	// 1. Direct TLS handshake succeeds with zero application bytes sent.
	res, err := builder.ProbeTLS(context.Background(), DefaultPolicy(), target)
	if err != nil || !res.OK || res.LatencyMs < 1 || res.ErrorClass != "" {
		t.Fatalf("direct probe=%+v err=%v", res, err)
	}
	if got := appBytesRead.Load(); got != 0 {
		t.Fatalf("probe sent %d application bytes; expected 0", got)
	}

	// 2. TLS trust failure classifies as tls_handshake_failed.
	untrustedBuilder, err := NewBuilder(BuilderOptions{
		BaseDialer:      netFixture,
		SystemResolver:  netFixture,
		TLSClientConfig: &tls.Config{MinVersion: tls.VersionTLS12, RootCAs: x509.NewCertPool()},
	})
	if err != nil {
		t.Fatal(err)
	}
	res, err = untrustedBuilder.ProbeTLS(context.Background(), DefaultPolicy(), target)
	if err != nil || res.OK || res.ErrorClass != "tls_handshake_failed" {
		t.Fatalf("untrusted probe=%+v err=%v", res, err)
	}

	// 3. Unreachable SOCKS5 proxy classifies as connection_failed.
	closedLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	closedAddr := closedLn.Addr().String()
	_ = closedLn.Close()
	socksPolicy := Policy{
		Proxy:    ProxyPolicy{Kind: ProxySOCKS5, Endpoint: closedAddr},
		Resolver: ResolverPolicy{Kind: ResolverSystem, Transport: ResolverTransportDirect},
	}
	res, err = builder.ProbeTLS(context.Background(), socksPolicy, target)
	if err != nil || res.OK || res.ErrorClass != "connection_failed" {
		t.Fatalf("dead socks probe=%+v err=%v", res, err)
	}

	// 4. DNS failure classifies as dns_failed.
	res, err = builder.ProbeTLS(context.Background(), socksPolicy, "missing.invalid:443")
	if err != nil || res.OK || res.ErrorClass != "dns_failed" {
		t.Fatalf("dns probe=%+v err=%v", res, err)
	}
}
