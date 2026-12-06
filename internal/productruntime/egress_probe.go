package productruntime

import (
	"context"
	"errors"

	"github.com/vibe-agi/vibermate/internal/egressnetwork"
	"github.com/vibe-agi/vibermate/internal/egressprofile"
	"github.com/vibe-agi/vibermate/internal/vlessprofile"
)

const ephemeralVLESSProbeRef = "secret://egress-vless/00000000000000000000000000000000"

// EgressTestRequest describes either a saved exit or an unsaved draft to probe
// with a fixed TCP+TLS handshake (no request content, no credentials).
type EgressTestRequest struct {
	EgressID egressprofile.ID
	Revision egressprofile.Revision
	Policy   *egressnetwork.Policy
	VLESS    *vlessprofile.ImportCommand
	Target   string
}

// EgressTestResult is the sanitized probe outcome returned to the control API.
type EgressTestResult struct {
	OK            bool
	LatencyMs     int64
	ErrorClass    string
	ProxyEndpoint string
}

// TestEgress performs a bounded TCP+TLS handshake through the requested saved
// or unsaved exit using its configured DNS settings.
func (r *Runtime) TestEgress(
	ctx context.Context,
	req EgressTestRequest,
) (EgressTestResult, error) {
	if r == nil || ctx == nil || r.network == nil {
		return EgressTestResult{}, egressprofile.ErrWriteNotCommitted
	}
	target := req.Target
	if target == "" {
		target = egressnetwork.DefaultProbeTarget
	}

	if req.VLESS != nil {
		if r.vlessProfiles == nil {
			return EgressTestResult{OK: false, ErrorClass: "vless_unavailable"}, nil
		}
		connector, cleanup, err := r.vlessProfiles.StartEphemeral(ctx, *req.VLESS)
		if err != nil {
			if errors.Is(err, vlessprofile.ErrInvalidURI) || errors.Is(err, egressprofile.ErrInvalidProfile) {
				return EgressTestResult{}, err
			}
			if errors.Is(err, egressprofile.ErrProfileNotFound) {
				return EgressTestResult{}, err
			}
			return EgressTestResult{OK: false, ErrorClass: "vless_unavailable"}, nil
		}
		defer cleanup()
		policy := egressnetwork.Policy{
			Proxy: egressnetwork.ProxyPolicy{
				Kind:               egressnetwork.ProxyVLESS,
				CredentialRef:      ephemeralVLESSProbeRef,
				CredentialRevision: 1,
			},
			Resolver:      req.VLESS.Resolver,
			DirectDomains: req.VLESS.DirectDomains,
		}
		probe, err := r.network.WithVLESS(connector).ProbeTLS(ctx, policy, target)
		if err != nil {
			return EgressTestResult{}, egressprofile.ErrInvalidProfile
		}
		return EgressTestResult{
			OK:         probe.OK,
			LatencyMs:  probe.LatencyMs,
			ErrorClass: probe.ErrorClass,
		}, nil
	}

	var policy egressnetwork.Policy
	switch {
	case req.Policy != nil:
		normalized, err := req.Policy.Normalize()
		if err != nil || normalized.Proxy.Kind == egressnetwork.ProxyVLESS {
			return EgressTestResult{}, egressprofile.ErrInvalidProfile
		}
		policy = normalized
	case req.EgressID != "":
		var loaded egressprofile.ProfileRevision
		if req.Revision > 0 {
			var err error
			loaded, err = r.egressProfiles.GetRevision(ctx, req.EgressID, req.Revision)
			if err != nil {
				return EgressTestResult{}, err
			}
		} else {
			profiles, err := r.egressProfiles.List(ctx)
			if err != nil {
				return EgressTestResult{}, err
			}
			found := false
			for _, candidate := range profiles {
				if candidate.ID == req.EgressID {
					loaded = candidate
					found = true
					break
				}
			}
			if !found {
				return EgressTestResult{}, egressprofile.ErrProfileNotFound
			}
		}
		policy = loaded.Policy
	default:
		return EgressTestResult{}, egressprofile.ErrInvalidProfile
	}

	probe, err := r.network.ProbeTLS(ctx, policy, target)
	if err != nil {
		return EgressTestResult{}, egressprofile.ErrInvalidProfile
	}
	result := EgressTestResult{
		OK:         probe.OK,
		LatencyMs:  probe.LatencyMs,
		ErrorClass: probe.ErrorClass,
	}
	if policy.Proxy.Kind == egressnetwork.ProxySOCKS5 {
		result.ProxyEndpoint = policy.Proxy.Endpoint
	}
	return result, nil
}
