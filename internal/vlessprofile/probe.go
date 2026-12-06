package vlessprofile

import (
	"context"
	"net"
	"net/netip"

	"github.com/vibe-agi/vibermate/internal/egressnetwork"
	"github.com/vibe-agi/vibermate/internal/vlesscore"
)

type ephemeralConnector struct {
	client *vlesscore.Client
}

func (c ephemeralConnector) DialContext(
	ctx context.Context,
	_ egressnetwork.ProxyPolicy,
	network string,
	address string,
) (net.Conn, error) {
	if c.client == nil {
		return nil, ErrUnavailable
	}
	return c.client.DialContext(ctx, network, address)
}

// StartEphemeral validates command (without writing to secretstore or caching a
// long-lived session) and starts a short-lived vlesscore client suitable for a
// single connectivity probe. Callers must always invoke the returned cleanup
// function when done.
func (m *Manager) StartEphemeral(
	ctx context.Context,
	command ImportCommand,
) (egressnetwork.VLESSConnector, func(), error) {
	if m == nil || ctx == nil || m.executable == "" {
		return nil, nil, ErrUnavailable
	}
	private, err := m.prepare(ctx, command)
	command.URI = ""
	command.TLS = nil
	if err != nil {
		return nil, nil, err
	}
	defer func() { private = payload{} }()

	var addresses []netip.Addr
	if literal, parseErr := netip.ParseAddr(private.Host); parseErr == nil {
		addresses = []netip.Addr{literal}
	} else {
		addresses, err = m.resolver.LookupNetIP(ctx, "ip", private.Host)
		if err != nil {
			return nil, nil, ErrUnavailable
		}
	}
	if len(addresses) == 0 {
		return nil, nil, ErrUnavailable
	}
	for _, address := range addresses {
		if !address.IsValid() || address.IsUnspecified() || address.Zone() != "" {
			return nil, nil, ErrUnavailable
		}
	}
	config, err := private.coreConfig()
	if err != nil {
		return nil, nil, ErrInvalidURI
	}
	config.Executable = m.executable
	config.Server = netip.AddrPortFrom(addresses[0].Unmap(), private.Port)
	client, err := vlesscore.Start(ctx, config)
	if err != nil {
		return nil, nil, ErrUnavailable
	}
	cleanup := func() {
		client.Close()
	}
	return ephemeralConnector{client: client}, cleanup, nil
}
