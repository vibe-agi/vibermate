// Package loopbackproxy implements authenticated HTTP CONNECT ingress for
// Capture-selected Environments. It owns handler and hijacked-connection
// lifecycle, but the Host owns the loopback listener and external publication.
package loopbackproxy

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"hash"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/vibe-agi/vibermate/internal/hopbyhop"
	"github.com/vibe-agi/vibermate/internal/recording"

	"golang.org/x/net/http2"

	"github.com/vibe-agi/vibermate/internal/accountoperation"
	"github.com/vibe-agi/vibermate/internal/blindtunnel"
	"github.com/vibe-agi/vibermate/internal/captureadmission"
	"github.com/vibe-agi/vibermate/internal/captureassignment"
	"github.com/vibe-agi/vibermate/internal/captureauthority"
	"github.com/vibe-agi/vibermate/internal/captureidentity"
	"github.com/vibe-agi/vibermate/internal/certidentity"
	"github.com/vibe-agi/vibermate/internal/clientadapter"
	"github.com/vibe-agi/vibermate/internal/connectionevent"
	"github.com/vibe-agi/vibermate/internal/connectionpolicy"
	"github.com/vibe-agi/vibermate/internal/egressaudit"
	"github.com/vibe-agi/vibermate/internal/egressnetwork"
	"github.com/vibe-agi/vibermate/internal/egressprofile"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/exchange"
	"github.com/vibe-agi/vibermate/internal/localca"
	"github.com/vibe-agi/vibermate/internal/nativemcp"
	"github.com/vibe-agi/vibermate/internal/offlinehold"
	"github.com/vibe-agi/vibermate/internal/openairesponses"
	"github.com/vibe-agi/vibermate/internal/operationcatalog"
	"github.com/vibe-agi/vibermate/internal/originaltransport"
	"github.com/vibe-agi/vibermate/internal/originidentity"
	"github.com/vibe-agi/vibermate/internal/protocolcore"
	"github.com/vibe-agi/vibermate/internal/protocolspec"
	"github.com/vibe-agi/vibermate/internal/rawevidence"
	"github.com/vibe-agi/vibermate/internal/transportprofile"
	"github.com/vibe-agi/vibermate/internal/upstreamservice"
	"github.com/vibe-agi/vibermate/internal/wireprofile"
)

const (
	maxInnerHeaderBytes         = 1 << 20
	defaultHandshakeLimit       = 10 * time.Second
	defaultAuditCompletionLimit = 2 * time.Second
	exchangeIDBytes             = 20
	blindTunnelFailureClass     = "tunnel_failed"
)

var ErrProxyStopping = errors.New("loopback proxy is stopping")

type ReasonCode string

const (
	ReasonProxyAuthenticationRequired     ReasonCode = "proxy_authentication_required"
	ReasonCaptureAdmissionRejected        ReasonCode = "capture_admission_rejected"
	ReasonClientEndpointNotConfigured     ReasonCode = "client_endpoint_not_configured"
	ReasonConnectAuthorityInvalid         ReasonCode = "connect_authority_invalid"
	ReasonConnectSNIMismatch              ReasonCode = "connect_sni_mismatch"
	ReasonApplicationProtocolUnavailable  ReasonCode = "application_protocol_unavailable"
	ReasonMITMUnavailable                 ReasonCode = "mitm_unavailable"
	ReasonRequestAuthorityMismatch        ReasonCode = "request_authority_mismatch"
	ReasonEnvironmentChanged              ReasonCode = "environment_changed"
	ReasonPathUnsupported                 ReasonCode = "path_unsupported"
	ReasonResponsesWebSocketUnsupported   ReasonCode = "responses_websocket_unsupported"
	ReasonRequestBodyInvalid              ReasonCode = "request_body_invalid"
	ReasonExchangeFailed                  ReasonCode = "exchange_failed"
	ReasonOriginalEgressFailed            ReasonCode = "original_egress_failed"
	ReasonProxyStopping                   ReasonCode = "proxy_stopping"
	ReasonConnectOnly                     ReasonCode = "connect_only"
	ReasonConnectionAuditUnavailable      ReasonCode = "connection_audit_unavailable"
	ReasonEnvironmentOperationUnsupported ReasonCode = "environment_operation_unsupported"
	ReasonBlindTunnelFailed               ReasonCode = "blind_tunnel_failed"
	ReasonUnsupportedUpgrade              ReasonCode = "unsupported_upgrade"
	ReasonConnectionDenied                ReasonCode = "connection_denied"
	ReasonCaptureEnvironmentUnavailable   ReasonCode = "capture_environment_unavailable"
	ReasonCaptureAuthorityUnavailable     ReasonCode = "capture_authority_unavailable"
	ReasonRawEvidenceUnavailable          ReasonCode = "raw_evidence_unavailable"
)

type CertificateAuthority interface {
	Identity() localca.RootIdentity
	Issue(context.Context, captureassignment.LeafIssuanceAdmission) (tls.Certificate, error)
}

type CaptureAssignmentAuthority interface {
	RegisterProviderConnection(
		context.Context,
		captureidentity.Reference,
		string,
		originidentity.ProviderOrigin,
	) (*captureassignment.ConnectionLease, error)
	BeginRequest(
		context.Context,
		captureidentity.Reference,
		string,
		environment.RequestFacts,
	) (*captureassignment.RequestLease, error)
}

type OriginalClient interface {
	Do(context.Context, originaltransport.Request) (*http.Response, error)
}

type ExchangeIDSource interface {
	NewExchangeID(context.Context) (string, error)
}

// BlindTunnelDialer opens the upstream side of a connection that is forwarded
// without decryption. It is separate from the model and original-origin
// transports because it never learns a path, header, or protocol.
type BlindTunnelDialer interface {
	Dial(
		context.Context,
		blindtunnel.DialRequest,
	) (net.Conn, offlinehold.Lease, error)
	BeginAction(
		context.Context,
		offlinehold.ActionRequest,
	) (*offlinehold.ActionLease, error)
}

type ConnectionJournal interface {
	Start(context.Context, connectionevent.Attempt) (*connectionevent.Connection, error)
}

type RandomExchangeIDSource struct {
	random io.Reader
}

func NewRandomExchangeIDSource(random io.Reader) RandomExchangeIDSource {
	return RandomExchangeIDSource{random: random}
}

func NewCryptographicExchangeIDSource() RandomExchangeIDSource {
	return NewRandomExchangeIDSource(rand.Reader)
}

func (source RandomExchangeIDSource) NewExchangeID(
	ctx context.Context,
) (string, error) {
	if source.random == nil {
		return "", errors.New("Exchange ID random source is nil")
	}
	if err := ctx.Err(); err != nil {
		return "", err
	}
	data := make([]byte, exchangeIDBytes)
	if _, err := io.ReadFull(source.random, data); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(data), nil
}

type Options struct {
	BodyAdmission *exchange.BodyAdmission
	OwnerContext  context.Context
	Admissions    captureadmission.Authorizer
	Assignments   CaptureAssignmentAuthority
	Exchanges     exchange.Executor
	Original      OriginalClient
	AccountReads  CapturedAccountReader
	Certificates  CertificateAuthority
	Connections   ConnectionJournal
	// Policy decides every proxied connection before any dial, DNS
	// resolution, or certificate issuance. A ClientEndpoint is not exempt. It
	// is read once per connection, so a rule change reaches the next
	// connection and never splits one across two revisions.
	Policy connectionpolicy.Source
	// Approvals answers a policy `ask`. Without it an ask cannot block on a
	// person, so it denies rather than degrading into an allow.
	Approvals             NetworkApprovals
	BlindTunnels          BlindTunnelDialer
	EgressDefaults        egressprofile.Resolver
	EgressAudit           egressaudit.Observer
	RawEvidence           rawevidence.RequestRecorder
	RawObservationTimeout time.Duration
	RawResponseBodyBytes  int
	ExchangeIDs           ExchangeIDSource
	NativeTools           nativemcp.Executor
	NativeOperationIDs    nativemcp.IDSource
	TargetObserver        TargetObserver
	HandshakeTimeout      time.Duration
	// UDP carries connect-udp requests; without it they are refused.
	UDP UDPOpener
}

// terminalFailureReporter is implemented by the production audit boundary.
// A blind tunnel has already moved bytes when its terminal is constructed, so
// an invalid terminal must cross this explicit durability boundary.
type terminalFailureReporter interface {
	ReportTerminalFailure(error)
}

type rawEvidenceFailureReporter interface {
	ReportRawEvidenceFailure(error)
}

type operation struct {
	retainedRelease func()
	connection      net.Conn
	cancel          context.CancelFunc
	withdrawn       bool
}

type Handler struct {
	udp            UDPOpener
	admissions     captureadmission.Authorizer
	assignments    CaptureAssignmentAuthority
	exchanges      exchange.Executor
	original       OriginalClient
	accountReads   CapturedAccountReader
	certificates   CertificateAuthority
	connections    ConnectionJournal
	policy         connectionpolicy.Source
	approvals      NetworkApprovals
	blindTunnels   BlindTunnelDialer
	egressDefaults egressprofile.Resolver
	egressAudit    egressaudit.Observer
	rawEvidence    rawevidence.RequestRecorder
	rawTimeout     time.Duration
	rawBodyBytes   int
	exchangeIDs    ExchangeIDSource
	nativeTools    nativemcp.Executor
	nativeIDs      nativemcp.IDSource
	targetObserver TargetObserver
	handshake      time.Duration
	clock          func() time.Time
	auditTimeout   time.Duration
	ownerContext   context.Context
	bodyAdmission  *exchange.BodyAdmission

	mu        sync.Mutex
	accepting bool
	active    map[*operation]struct{}
	changed   chan struct{}
	stopOwner func() bool
}

func New(options Options) (*Handler, error) {
	if options.BodyAdmission != nil {
		if err := options.BodyAdmission.Policy().Validate(); err != nil {
			return nil, err
		}
	}
	if options.OwnerContext == nil ||
		options.Admissions == nil ||
		options.Assignments == nil ||
		options.Exchanges == nil ||
		options.Original == nil ||
		options.Certificates == nil ||
		options.Connections == nil ||
		options.ExchangeIDs == nil {
		return nil, errors.New("loopback proxy dependencies are incomplete")
	}
	if options.BlindTunnels != nil && options.EgressDefaults == nil {
		return nil, errors.New("blind tunnel forwarding requires egress defaults")
	}
	if options.HandshakeTimeout == 0 {
		options.HandshakeTimeout = defaultHandshakeLimit
	}
	if options.HandshakeTimeout < 0 {
		return nil, errors.New("TLS handshake timeout must be positive")
	}
	rawTimeout := options.RawObservationTimeout
	rawBodyBytes := options.RawResponseBodyBytes
	if options.RawEvidence != nil {
		if rawTimeout == 0 {
			rawTimeout = rawevidence.DefaultObservationLimit
		}
		if rawBodyBytes == 0 {
			rawBodyBytes = rawevidence.DefaultMaximumBodyBytes
		}
		if rawTimeout <= 0 || rawBodyBytes <= 0 ||
			rawBodyBytes > rawevidence.DefaultMaximumBodyBytes {
			return nil, errors.New("client raw evidence configuration is invalid")
		}
	}
	handler := &Handler{
		bodyAdmission:  options.BodyAdmission,
		admissions:     options.Admissions,
		assignments:    options.Assignments,
		exchanges:      options.Exchanges,
		original:       options.Original,
		accountReads:   options.AccountReads,
		certificates:   options.Certificates,
		connections:    options.Connections,
		policy:         options.Policy,
		approvals:      options.Approvals,
		blindTunnels:   options.BlindTunnels,
		egressDefaults: options.EgressDefaults,
		egressAudit:    options.EgressAudit,
		rawEvidence:    options.RawEvidence,
		rawTimeout:     rawTimeout,
		rawBodyBytes:   rawBodyBytes,
		exchangeIDs:    options.ExchangeIDs,
		nativeTools:    options.NativeTools,
		nativeIDs:      options.NativeOperationIDs,
		targetObserver: options.TargetObserver,
		udp:            options.UDP,
		handshake:      options.HandshakeTimeout,
		clock:          time.Now,
		auditTimeout:   defaultAuditCompletionLimit,
		ownerContext:   options.OwnerContext,
		accepting:      true,
		active:         make(map[*operation]struct{}),
		changed:        make(chan struct{}),
	}
	handler.stopOwner = context.AfterFunc(options.OwnerContext, handler.BeginShutdown)
	return handler, nil
}

func (handler *Handler) ServeHTTP(
	writer http.ResponseWriter,
	request *http.Request,
) {
	active, err := handler.begin()
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonProxyStopping, "")
		return
	}
	defer handler.finish(active)
	if request == nil {
		writeReason(writer, http.StatusMethodNotAllowed, ReasonConnectOnly, "")
		return
	}
	// Every opening phase and attached transport has the same cancel owner.
	operationContext, cancelOperation := context.WithCancel(request.Context())
	defer cancelOperation()
	request = request.WithContext(operationContext)
	if !handler.attachCancellation(active, cancelOperation) {
		return
	}
	// The UDP path records its own connection, policy and egress.
	if isConnectUDP(request) {
		handler.serveConnectUDP(writer, request)
		return
	}
	// The host and the port are separate facts on the record. Writing the
	// authority into the host field would state the port twice, and every
	// reader that joins them would show it twice.
	// The split here is syntactic on purpose. The journal records what the
	// client asked for, including an authority that is not a usable name: an
	// operator investigating "my client cannot reach anything" has to be able
	// to see the refusal, and a record that refused to hold the request would
	// hide exactly the case worth seeing.
	requestedHost := request.Host
	port := uint16(0)
	if splitHost, splitPort, splitErr := net.SplitHostPort(request.Host); splitErr == nil {
		requestedHost = splitHost
		if parsedPort, parseErr := strconv.ParseUint(splitPort, 10, 16); parseErr == nil {
			port = uint16(parsedPort)
		}
	}
	if request.Method != http.MethodConnect && request.URL != nil && request.URL.IsAbs() && request.URL.Scheme == "http" {
		if targetHost, targetPort, err := cleartextAuthority(request.URL.Host); err == nil {
			requestedHost, port = targetHost, targetPort
		}
	}
	// The journal opens before the method check so a rejection is recorded
	// rather than invisible. Design 06 section 4.1 requires allowed, denied,
	// timed-out, and failed attempts alike to leave evidence; an operator
	// investigating "my client cannot reach anything" must be able to see the
	// refusal.
	audit, err := handler.connections.Start(
		request.Context(),
		connectionevent.Attempt{
			Source: connectionevent.Source{
				Confidence: connectionevent.SourceConfidenceUnknown,
			},
			RequestedHost: requestedHost,
			Port:          port,
		},
	)
	if err != nil {
		writeReason(
			writer,
			http.StatusServiceUnavailable,
			ReasonConnectionAuditUnavailable,
			"",
		)
		return
	}
	var counted *countingConnection
	terminal := false
	terminalEvidence := connectionevent.TerminalEvidence{
		Outcome:    connectionevent.OutcomeFailed,
		ErrorClass: string(ReasonMITMUnavailable),
	}
	defer func() {
		if terminal {
			return
		}
		if counted != nil {
			terminalEvidence.BytesUp = counted.bytesRead.Load()
			terminalEvidence.BytesDown = counted.bytesWritten.Load()
		}
		handler.finishConnectionAudit(audit, terminalEvidence)
	}()

	cleartextForward := request.Method != http.MethodConnect &&
		request.URL != nil &&
		request.URL.IsAbs()
	if request.Method != http.MethodConnect && !cleartextForward {
		if handler.denyConnection(
			request.Context(),
			audit,
			connectionevent.Source{
				Confidence: connectionevent.SourceConfidenceUnknown,
			},
			ReasonConnectOnly,
		) != nil {
			writeReason(
				writer,
				http.StatusServiceUnavailable,
				ReasonConnectionAuditUnavailable,
				"",
			)
			return
		}
		terminal = true
		writeReason(writer, http.StatusMethodNotAllowed, ReasonConnectOnly, "")
		return
	}
	rawCapability, authErr := consumeProxyAuthorization(request.Header)
	if authErr != nil {
		if handler.denyConnection(
			request.Context(),
			audit,
			connectionevent.Source{
				Confidence: connectionevent.SourceConfidenceUnknown,
			},
			ReasonProxyAuthenticationRequired,
		) != nil {
			writeReason(
				writer,
				http.StatusServiceUnavailable,
				ReasonConnectionAuditUnavailable,
				"",
			)
			return
		}
		terminal = true
		writeReason(
			writer,
			http.StatusProxyAuthRequired,
			ReasonProxyAuthenticationRequired,
			"",
		)
		return
	}
	admission, err := authorizeCaptureAdmission(
		request.Context(),
		handler.admissions,
		rawCapability,
	)
	if err != nil && errors.Is(err, captureauthority.ErrUnavailable) {
		// Storage could not answer, so the credential was not rejected: tell
		// the agent to retry instead of failing as if it had been revoked.
		if handler.denyConnection(
			request.Context(),
			audit,
			connectionevent.Source{
				Confidence: connectionevent.SourceConfidenceUnknown,
			},
			ReasonCaptureAuthorityUnavailable,
		) != nil {
			writeReason(
				writer,
				http.StatusServiceUnavailable,
				ReasonConnectionAuditUnavailable,
				"",
			)
			return
		}
		terminal = true
		writer.Header().Set("Retry-After", "1")
		writeReason(writer, http.StatusServiceUnavailable, ReasonCaptureAuthorityUnavailable, "")
		return
	}
	if err != nil {
		if handler.denyConnection(
			request.Context(),
			audit,
			connectionevent.Source{
				Confidence: connectionevent.SourceConfidenceUnknown,
			},
			ReasonCaptureAdmissionRejected,
		) != nil {
			writeReason(
				writer,
				http.StatusServiceUnavailable,
				ReasonConnectionAuditUnavailable,
				"",
			)
			return
		}
		terminal = true
		writeReason(writer, http.StatusForbidden, ReasonCaptureAdmissionRejected, "")
		return
	}
	if authority, ok := handler.admissions.(interface {
		Retain(context.Context, captureadmission.Admission, func()) (func(), error)
	}); ok {
		release, retainErr := authority.Retain(request.Context(), admission, func() { handler.withdraw(active) })
		// A failed final read may still own a registered subscription. Its
		// rejection audit belongs to the same outer operation as successful ingress.
		handler.mu.Lock()
		active.retainedRelease = release
		handler.mu.Unlock()
		if retainErr != nil {
			if errors.Is(retainErr, captureauthority.ErrUnavailable) {
				writer.Header().Set("Retry-After", "1")
				writeReason(writer, http.StatusServiceUnavailable, ReasonCaptureAuthorityUnavailable, "")
				return
			}
			writeReason(writer, http.StatusForbidden, ReasonCaptureAdmissionRejected, "")
			return
		}
	}
	source := connectionSource(admission)
	capture, err := admission.CaptureReference()
	if err != nil {
		if handler.denyConnection(request.Context(), audit, source, ReasonCaptureAdmissionRejected) == nil {
			terminal = true
			writeReason(writer, http.StatusForbidden, ReasonCaptureAdmissionRejected, "")
			return
		}
		writeReason(writer, http.StatusServiceUnavailable, ReasonConnectionAuditUnavailable, "")
		return
	}
	_ = audit.BindObservationScope(audit.OriginalObservationScope(admission.RecordingScope()))
	// A cleartext forward-proxy request carries its target in an absolute
	// request-target. It enters the model pipeline only when the exact target
	// was frozen from this verified Agent's client configuration; every other
	// cleartext request remains an ordinary blind forward.
	if cleartextForward {
		policyHost, policyPort := policyTarget(request, true)
		outcome, denialReason := handler.decideConnection(
			request.Context(), source, capture.Key(), policyHost, policyPort,
		)
		if outcome.Decision != connectionpolicy.DecisionAllow {
			if handler.denyConnection(request.Context(), audit, source, denialReason) != nil {
				writeReason(writer, http.StatusServiceUnavailable, ReasonConnectionAuditUnavailable, "")
				return
			}
			terminal = true
			writeReason(writer, http.StatusForbidden, ReasonConnectionDenied, outcome.RuleID)
			return
		}
		providerOrigin, originErr := cleartextProviderOrigin(request.URL)
		if originErr != nil {
			writeReason(writer, http.StatusBadRequest, ReasonConnectAuthorityInvalid, "")
			return
		}
		connectionLease, registerErr := handler.assignments.RegisterProviderConnection(
			request.Context(), capture, audit.ID(), providerOrigin,
		)
		if registerErr != nil {
			if handler.denyConnection(request.Context(), audit, source, ReasonCaptureEnvironmentUnavailable) != nil {
				writeReason(writer, http.StatusServiceUnavailable, ReasonConnectionAuditUnavailable, "")
				return
			}
			terminal = true
			writeReason(writer, http.StatusServiceUnavailable, ReasonCaptureEnvironmentUnavailable, "")
			return
		}
		defer connectionLease.Close()
		binding := connectionLease.Binding()
		if outcome.Explicit || (!connectionLease.Environment().SystemOwned() && binding.Mode != environment.ConnectionModeBlind) {
			request = request.WithContext(egressnetwork.WithTargetAccess(request.Context(), egressnetwork.TargetAccessOwnerConfigured))
		}
		if binding.Mode == environment.ConnectionModeBlind {
			terminal = handler.serveCleartextForward(
				writer,
				request,
				active,
				audit,
				source,
				outcome.RuleID,
			)
			return
		}
		snapshot := connectionLease.Environment()
		endpoint, exists := snapshot.LookupCompiledClientOrigin(binding.ClientOrigin)
		if !exists || endpoint.ID() != binding.ClientEndpointID {
			writeReason(writer, http.StatusMisdirectedRequest, ReasonEnvironmentChanged, "")
			return
		}
		if err := audit.Decide(request.Context(), connectionevent.DecisionEvidence{
			Source: source, Decision: connectionevent.DecisionAllow,
			RuleID: outcome.RuleID, RouteHost: providerOrigin.Host(),
			EnvironmentID: snapshot.ID(), EnvironmentName: snapshot.Name(),
			EnvironmentRevision: snapshot.Revision(),
			ClientEndpointID:    endpoint.ID(), ClientEndpointRevision: endpoint.Revision(),
			EgressScope:          connectionevent.EgressScopeEnvironment,
			EgressSource:         connectionevent.EgressSourceEnvironmentDefault,
			EgressPolicyRevision: uint64(snapshot.Revision()),
			Decryption:           connectionevent.DecryptionCleartext,
		}); err != nil {
			writeReason(writer, http.StatusServiceUnavailable, ReasonConnectionAuditUnavailable, "")
			return
		}
		if err := audit.Connected(request.Context(), connectionevent.ConnectedEvidence{
			RouteHost: providerOrigin.Host(),
		}); err != nil {
			writeReason(writer, http.StatusServiceUnavailable, ReasonConnectionAuditUnavailable, "")
			return
		}
		handler.serveInner(
			writer, request, admission, capture, connectionLease,
			transportprofile.Observation{}, audit,
		)
		handler.finishConnectionAudit(audit, connectionevent.TerminalEvidence{
			Outcome: connectionevent.OutcomeCompleted,
		})
		terminal = true
		return
	}
	origin, host, err := connectOrigin(request.Host)
	if err != nil {
		if handler.denyConnection(
			request.Context(),
			audit,
			source,
			ReasonConnectAuthorityInvalid,
		) != nil {
			writeReason(
				writer,
				http.StatusServiceUnavailable,
				ReasonConnectionAuditUnavailable,
				"",
			)
			return
		}
		terminal = true
		writeReason(writer, http.StatusBadRequest, ReasonConnectAuthorityInvalid, "")
		return
	}
	providerOrigin, err := originidentity.ParseProviderOrigin(origin.String())
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonConnectAuthorityInvalid, "")
		return
	}
	connectionLease, err := handler.assignments.RegisterProviderConnection(
		request.Context(), capture, audit.ID(), providerOrigin,
	)
	if err != nil {
		if handler.denyConnection(request.Context(), audit, source, ReasonCaptureEnvironmentUnavailable) != nil {
			writeReason(writer, http.StatusServiceUnavailable, ReasonConnectionAuditUnavailable, "")
			return
		}
		terminal = true
		writeReason(writer, http.StatusServiceUnavailable, ReasonCaptureEnvironmentUnavailable, "")
		return
	}
	defer connectionLease.Close()
	snapshot := connectionLease.Environment()
	binding := connectionLease.Binding()
	policyHost, policyPort := policyTarget(request, false)
	outcome, denialReason := handler.decideConnection(
		request.Context(), source, capture.Key(), policyHost, policyPort,
	)
	if outcome.Decision != connectionpolicy.DecisionAllow {
		if handler.denyConnection(request.Context(), audit, source, denialReason) != nil {
			writeReason(writer, http.StatusServiceUnavailable, ReasonConnectionAuditUnavailable, "")
			return
		}
		terminal = true
		writeReason(writer, http.StatusForbidden, ReasonConnectionDenied, outcome.RuleID)
		return
	}
	if outcome.Explicit || (!snapshot.SystemOwned() && binding.Mode != environment.ConnectionModeBlind) {
		request = request.WithContext(egressnetwork.WithTargetAccess(request.Context(), egressnetwork.TargetAccessOwnerConfigured))
	}
	if binding.Mode == environment.ConnectionModeBlind {
		// The selected Environment does not intercept this exact origin. The
		// connection remains attributed to that Environment but is forwarded
		// without TLS termination or payload inspection.
		terminal = handler.serveBlindTunnel(
			writer,
			request,
			active,
			audit,
			source,
			outcome,
			// Dial the canonical authority that policy and audit evaluated,
			// never the client's spelling of it.
			net.JoinHostPort(host, strconv.Itoa(int(port))),
			host,
			port,
			snapshot,
		)
		return
	}
	endpoint, exists := snapshot.LookupCompiledClientOrigin(binding.ClientOrigin)
	if binding.Mode != environment.ConnectionModeClientTools && (!exists || endpoint.ID() != binding.ClientEndpointID) {
		if handler.denyConnection(request.Context(), audit, source, ReasonEnvironmentChanged) == nil {
			terminal = true
			writeReason(writer, http.StatusMisdirectedRequest, ReasonEnvironmentChanged, "")
			return
		}
		writeReason(writer, http.StatusServiceUnavailable, ReasonConnectionAuditUnavailable, "")
		return
	}
	purpose := connectionevent.InspectionPurpose("")
	if binding.Mode == environment.ConnectionModeClientTools {
		purpose = connectionevent.InspectionPurposeClientTools
	}
	if err := audit.Decide(
		request.Context(),
		connectionevent.DecisionEvidence{
			InspectionPurpose:      purpose,
			Source:                 source,
			Decision:               connectionevent.DecisionAllow,
			RuleID:                 outcome.RuleID,
			RouteHost:              origin.Host(),
			EnvironmentID:          snapshot.ID(),
			EnvironmentName:        snapshot.Name(),
			EnvironmentRevision:    snapshot.Revision(),
			ClientEndpointID:       endpoint.ID(),
			ClientEndpointRevision: endpoint.Revision(),
			EgressScope:            connectionevent.EgressScopeEnvironment,
			EgressSource:           connectionevent.EgressSourceEnvironmentDefault,
			EgressPolicyRevision:   uint64(snapshot.Revision()),
			Decryption:             connectionevent.DecryptionMITM,
		},
	); err != nil {
		writeReason(
			writer,
			http.StatusServiceUnavailable,
			ReasonConnectionAuditUnavailable,
			"",
		)
		return
	}
	hijacker, ok := writer.(http.Hijacker)
	if !ok {
		writeReason(writer, http.StatusInternalServerError, ReasonMITMUnavailable, "")
		return
	}
	connection, buffered, err := hijacker.Hijack()
	if err != nil {
		return
	}
	counted = &countingConnection{Conn: &hijackedConnection{Conn: connection, reader: buffered.Reader}}
	if !handler.attachConnection(active, counted) {
		terminalEvidence.Outcome = connectionevent.OutcomeCanceled
		terminalEvidence.ErrorClass = string(ReasonProxyStopping)
		_ = counted.Close()
		return
	}
	defer counted.Close()
	if err := writeConnectEstablished(buffered); err != nil {
		return
	}
	if err := handler.serveTLS(
		request.Context(),
		counted,
		host,
		admission,
		capture,
		connectionLease,
		audit,
	); err != nil {
		terminalEvidence.Outcome, terminalEvidence.ErrorClass =
			connectionTerminalOf(err)
		return
	}
	terminalEvidence.Outcome = connectionevent.OutcomeCompleted
	terminalEvidence.ErrorClass = ""
}

func (handler *Handler) serveTLS(
	parent context.Context,
	connection net.Conn,
	expectedHost string,
	admission captureadmission.Admission,
	capture captureidentity.Reference,
	connectionLease *captureassignment.ConnectionLease,
	audit *connectionevent.Connection,
) error {
	if connectionLease == nil {
		return errors.New(string(ReasonCaptureEnvironmentUnavailable))
	}
	binding := connectionLease.Binding()
	handshakeContext, cancel := context.WithTimeout(parent, handler.handshake)
	defer cancel()
	observation, replay, err := transportprofile.CaptureClientHello(
		handshakeContext,
		connection,
		transportprofile.DefaultMaxClientHelloBytes,
	)
	if err != nil {
		return err
	}
	protocols := []wireprofile.ApplicationProtocol{
		wireprofile.ApplicationProtocolHTTP2,
		wireprofile.ApplicationProtocolHTTP1,
	}
	nextProtos, err := downstreamNextProtos(protocols, observation.OfferedALPN())
	if err != nil {
		return err
	}
	observedSNI := ""
	config := &tls.Config{
		MinVersion: tls.VersionTLS12,
		NextProtos: nextProtos,
		GetCertificate: func(hello *tls.ClientHelloInfo) (*tls.Certificate, error) {
			if hello == nil {
				return nil, errors.New(string(ReasonMITMUnavailable))
			}
			observedSNI = hello.ServerName
			if !sniMatches(expectedHost, hello.ServerName) {
				return nil, errors.New(string(ReasonConnectSNIMismatch))
			}
			san, err := certidentity.NewDNSName(hello.ServerName)
			if err != nil {
				return nil, errors.Join(
					errors.New(string(ReasonMITMUnavailable)),
					err,
				)
			}
			leafAdmission, err := connectionLease.AdmitLeaf(
				hello.Context(),
				handler.certificates.Identity().Revision(),
				san,
				certidentity.LeafKeyAlgorithmECDSAP256,
			)
			if err != nil {
				return nil, errors.Join(
					errors.New(string(ReasonMITMUnavailable)),
					err,
				)
			}
			certificate, err := handler.certificates.Issue(
				hello.Context(),
				leafAdmission,
			)
			if err != nil {
				return nil, errors.Join(
					errors.New(string(ReasonMITMUnavailable)),
					err,
				)
			}
			return &certificate, nil
		},
	}
	secured := tls.Server(replay, config)
	if err := secured.HandshakeContext(handshakeContext); err != nil {
		return err
	}
	connectionState := secured.ConnectionState()
	observation, err = observation.WithDownstreamNegotiatedALPN(
		connectionState.NegotiatedProtocol,
	)
	if err != nil {
		return err
	}
	if err := audit.Connected(
		parent,
		connectionevent.ConnectedEvidence{
			ObservedSNI: observedSNI,
			RouteHost:   binding.ProviderOrigin.Host(),
		},
	); err != nil {
		return fmt.Errorf("record connected ConnectionEvent: %w", err)
	}
	// Serve/ServeConn can return while an inner HTTP handler is still unwinding.
	// Close handler admission before waiting, so late server dispatch cannot race
	// WaitGroup.Add. Connection/request leases and audit finish only after this join.
	parent, cancelInner := context.WithCancel(parent)
	var innerMu sync.Mutex
	var innerClosing bool
	var innerHandlers sync.WaitGroup
	defer func() {
		innerMu.Lock()
		innerClosing = true
		innerMu.Unlock()
		cancelInner()
		_ = secured.Close()
		innerHandlers.Wait()
	}()
	listener := newSingleConnListener(secured)
	inner := &http.Server{
		BaseContext: func(net.Listener) context.Context { return parent },
		Handler: http.HandlerFunc(func(
			writer http.ResponseWriter,
			request *http.Request,
		) {
			innerMu.Lock()
			if innerClosing {
				innerMu.Unlock()
				return
			}
			innerHandlers.Add(1)
			innerMu.Unlock()
			defer innerHandlers.Done()
			state := connectionState
			request.TLS = &state
			handler.serveInner(
				writer,
				request,
				admission,
				capture,
				connectionLease,
				observation,
				audit,
			)
		}),
		ReadHeaderTimeout: handler.handshake,
		IdleTimeout:       90 * time.Second,
		MaxHeaderBytes:    maxInnerHeaderBytes,
		ErrorLog:          log.New(io.Discard, "", 0),
	}
	h2Server := &http2.Server{
		MaxConcurrentStreams:         32,
		MaxDecoderHeaderTableSize:    4096,
		MaxEncoderHeaderTableSize:    4096,
		MaxReadFrameSize:             1 << 20,
		MaxUploadBufferPerConnection: 1 << 20,
		MaxUploadBufferPerStream:     1 << 20,
		ReadIdleTimeout:              30 * time.Second,
		PingTimeout:                  10 * time.Second,
		WriteByteTimeout:             handler.handshake,
	}
	if connectionState.NegotiatedProtocol ==
		string(wireprofile.ApplicationProtocolHTTP2) {
		h2Server.ServeConn(secured, &http2.ServeConnOpts{
			Context:    parent,
			BaseConfig: inner,
			Handler:    inner.Handler,
		})
		return nil
	}
	err = inner.Serve(listener)
	if errors.Is(err, net.ErrClosed) || errors.Is(err, http.ErrServerClosed) {
		return nil
	}
	return err
}

func (handler *Handler) serveInner(
	writer http.ResponseWriter,
	request *http.Request,
	admission captureadmission.Admission,
	capture captureidentity.Reference,
	connectionLease *captureassignment.ConnectionLease,
	observation transportprofile.Observation,
	audit *connectionevent.Connection,
) {
	if authority, ok := handler.admissions.(interface {
		Revalidate(context.Context, captureadmission.Admission) (captureauthority.Validity, error)
	}); ok {
		if _, err := authority.Revalidate(request.Context(), admission); err != nil {
			// The request is refused either way. When the authority could not
			// be read at all, the credential was not rejected: say so, so the
			// agent retries instead of ending the conversation.
			if errors.Is(err, captureauthority.ErrUnavailable) {
				writer.Header().Set("Retry-After", "1")
				writeReason(writer, http.StatusServiceUnavailable, ReasonCaptureAuthorityUnavailable, "")
				return
			}
			writeReason(writer, http.StatusForbidden, ReasonCaptureAdmissionRejected, "")
			return
		}
	}
	if connectionLease == nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonCaptureEnvironmentUnavailable, "")
		return
	}
	binding := connectionLease.Binding()
	secureRequest := request != nil && request.URL != nil &&
		!request.URL.IsAbs() && request.TLS != nil
	cleartextRequest := request != nil && request.URL != nil &&
		request.URL.IsAbs() && request.URL.Scheme == "http" &&
		request.URL.Scheme == binding.ProviderOrigin.Scheme()
	observed := &observedResponseWriter{ResponseWriter: writer}
	reason := "rejected"
	if handler.targetObserver != nil {
		writer = observed
		defer func() {
			if reason == "rejected" && observed.status >= 200 && observed.status < 400 {
				reason = "completed"
			}
			handler.targetObserver.Observe(observationOf(request, binding.ProviderOrigin, observed.status, reason))
		}()
	}
	if (!secureRequest && !cleartextRequest) ||
		!authorityMatches(request.Host, binding.ProviderOrigin) {
		reason = "request_authority_mismatch"
		writeReason(
			writer,
			http.StatusMisdirectedRequest,
			ReasonRequestAuthorityMismatch,
			"",
		)
		return
	}
	request.Header.Del("Proxy-Authorization")
	request.Header.Del("Proxy-Connection")
	if request.URL.Path == environment.ClientToolMCPPath {
		access := connectionLease.Environment().Aggregate().ClientToolAccess
		if access == nil || !access.Enabled {
			reason = "permission_off"
			writeReason(writer, http.StatusForbidden, ReasonEnvironmentOperationUnsupported, "")
			return
		}
	}
	beginRawScope := func() func() {
		if handler.rawEvidence != nil {
			scopeKind, scopeID, err := rawEvidenceScope(capture)
			if err != nil {
				handler.reportRawEvidenceFailure(fmt.Errorf(
					"resolve Raw evidence scope: %w", err,
				))
			} else {
				scopeLease, beginErr := handler.rawEvidence.BeginScope(
					request.Context(), scopeKind, scopeID,
				)
				if beginErr != nil {
					handler.reportRawEvidenceFailure(fmt.Errorf(
						"begin Raw evidence scope: %w", beginErr,
					))
				} else {
					return scopeLease.Release
				}
			}
		}
		return func() {}
	}
	clientProtocol, err := downstreamProtocolOf(request)
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonRequestBodyInvalid, "")
		return
	}
	transport := protocolspec.ClientOperationTransportHTTP
	if isWebSocketUpgrade(request) {
		transport = protocolspec.ClientOperationTransportWebSocket
	}
	requestLease, err := handler.assignments.BeginRequest(
		request.Context(), capture, audit.ID(), environment.RequestFacts{
			Target: protocolspec.RequestTarget{
				Method: request.Method, Path: request.URL.Path,
				RawPath: request.URL.RawPath, RawQuery: request.URL.RawQuery,
				Transport: transport,
			},
			DownstreamProtocol: clientProtocol,
		},
	)
	if err != nil {
		if errors.Is(err, captureassignment.ErrConnectionNotFound) ||
			errors.Is(err, captureassignment.ErrOperationInProgress) ||
			errors.Is(err, environment.ErrInvalidEnvironment) {
			writer.Header().Set("Connection", "close")
			reason = "environment_changed"
			writeReason(writer, http.StatusMisdirectedRequest, ReasonEnvironmentChanged, "")
			return
		}
		writeReason(
			writer,
			http.StatusUnprocessableEntity,
			ReasonPathUnsupported,
			protocolReasonCode(err),
		)
		reason = "target_unproven"
		return
	}
	defer requestLease.Release()
	plan := requestLease.Plan()
	if native, ok := plan.ClientToolPlan(); ok {
		if handler.nativeTools == nil || handler.nativeIDs == nil {
			reason = "native_executor_unavailable"
			writeReason(writer, http.StatusForbidden, ReasonEnvironmentOperationUnsupported, "")
			return
		}
		auth := strings.TrimSpace(request.Header.Get("Authorization"))
		authParts := strings.Fields(auth)
		placeholder := auth == "vibermate-local-proxy" ||
			(len(authParts) == 2 && strings.EqualFold(authParts[0], "Bearer") && authParts[1] == "vibermate-local-proxy")
		if (auth == "" && strings.TrimSpace(request.Header.Get("Cookie")) == "") || placeholder {
			reason = "original_login_unavailable"
			writeReason(writer, http.StatusForbidden, ReasonCaptureAdmissionRejected, "")
			return
		}
		id, err := handler.nativeIDs.NewNativeOperationID(request.Context())
		if err != nil {
			writeReason(writer, http.StatusServiceUnavailable, ReasonProxyStopping, "")
			return
		}
		// The absolute target comes only from the frozen exact native route.
		nativeRequest := request.Clone(request.Context())
		nativeRequest.URL.Scheme = "https"
		nativeRequest.URL.Host = native.Route().TargetOrigin.HTTPAuthority()
		nativeRequest.Host = nativeRequest.URL.Host
		captured, err := nativemcp.NewCapturedRequest(requestLease, admission, nativeRequest, id)
		if err != nil {
			reason = "target_unproven"
			writeReason(writer, http.StatusUnprocessableEntity, ReasonPathUnsupported, "")
			return
		}
		terminal := handler.nativeTools.Serve(request.Context(), captured, writer)
		if terminal.Reason != "" {
			reason = string(terminal.Reason)
		} else if terminal.Outcome == nativemcp.OutcomeCompleted {
			reason = "completed"
		}
		return
	}
	operation := plan.Operation()
	if operation.Kind() != protocolspec.ClientOperationSemantic {
		defer beginRawScope()()
	}
	clientDialect := plan.ProtocolPlan().ClientDialect()
	if operation.Kind() == protocolspec.ClientOperationUnsupported {
		// Unsupported WebSocket operations are an operation-catalog fact, not a
		// property of one frozen client build. Returning the bounded upgrade
		// response only after the exact operation matched keeps unknown paths
		// fail-closed while allowing signed, newer Codex releases to use their
		// HTTPS transport without teaching the proxy every release digest.
		if operation.Transport() == protocolspec.ClientOperationTransportWebSocket {
			writeReason(writer, http.StatusUpgradeRequired, ReasonResponsesWebSocketUnsupported, "")
			return
		}
		writeReason(writer, http.StatusUnprocessableEntity, ReasonPathUnsupported, "")
		return
	}
	// An upgrade the proxy cannot serve is refused explicitly. Answering it as
	// an ordinary request would tell a client it negotiated a protocol this
	// proxy never spoke, which it discovers only once it starts sending
	// frames.
	if isWebSocketUpgrade(request) &&
		operation.Transport() != protocolspec.ClientOperationTransportWebSocket {
		drainBounded(request.Body, operation.MaxBodyBytes())
		writeDialectReason(
			writer,
			clientDialect,
			http.StatusUpgradeRequired,
			ReasonUnsupportedUpgrade,
		)
		return
	}
	// A token count on a translated route is answered here, from what the
	// route's provider side would send (design 10); it never reaches an
	// origin. The arm is chosen from the frozen plan before any body is read,
	// and every other plan keeps the refusal below.
	if estimator, local := handler.localTokenCounter(operation, plan); local {
		handler.serveTokenCount(writer, request, admission, plan, audit, estimator)
		return
	}
	// Admission is decided from the frozen payload class before any body is
	// read, so a request whose typed handling plan does not exist cannot place
	// client payload in a buffer that outlives this decision.
	if !admitsLocalDispatch(operation, request) {
		drainBounded(request.Body, operation.MaxBodyBytes())
		writeDialectReason(
			writer,
			clientDialect,
			http.StatusUnprocessableEntity,
			ReasonEnvironmentOperationUnsupported,
		)
		return
	}
	var bodyLease *exchange.BodyLease
	if operation.Kind() == protocolspec.ClientOperationSemantic && handler.bodyAdmission != nil {
		if err := handler.bodyAdmission.CheckPlan(plan); err != nil {
			writeReason(writer, http.StatusRequestEntityTooLarge, ReasonRequestBodyInvalid, "")
			return
		}
		bodyLease, err = handler.bodyAdmission.AcquirePlan(request.Context(), plan)
		if err != nil {
			writeReason(writer, http.StatusServiceUnavailable, ReasonProxyStopping, "")
			return
		}
		defer bodyLease.Release()
		// Waiters install no callbacks. Join an entered Close before returning
		// the full slot, even when cancellation has already been observed.
		defer joinBodyCancellation(request.Context(), request.Body)()
	}
	if operation.Kind() == protocolspec.ClientOperationSemantic {
		defer beginRawScope()()
	}
	body, err := readBounded(request.Body, operation.MaxBodyBytes())
	if err != nil {
		writeReason(writer, http.StatusRequestEntityTooLarge, ReasonRequestBodyInvalid, "")
		return
	}
	exchangeID, err := handler.exchangeIDs.NewExchangeID(request.Context())
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonProxyStopping, "")
		return
	}
	switch operation.Kind() {
	case protocolspec.ClientOperationSemantic:
		handler.serveSemantic(
			writer,
			request,
			admission,
			plan,
			exchangeID,
			body,
			observation,
			audit,
			bodyLease,
		)
	case protocolspec.ClientOperationAuxiliary:
		handler.serveAgentProbe(
			writer,
			request,
			plan,
			audit.ID(),
			exchangeID,
			body, audit.ObservationStamp(),
		)
	case protocolspec.ClientOperationOpaque:
		handler.serveOriginal(
			writer,
			request,
			plan,
			audit.ID(),
			exchangeID,
			body, audit.ObservationStamp(),
		)
	case protocolspec.ClientOperationAccountRead:
		handler.serveAccountRead(writer, request, plan, audit.ID(), exchangeID, audit.ObservationStamp())
	default:
		writeReason(writer, http.StatusUnprocessableEntity, ReasonPathUnsupported, "")
	}
}

type CapturedAccountReader interface {
	ReadCaptured(context.Context, environment.RequestPlan, accountoperation.Source) (accountoperation.Result, error)
}

func (handler *Handler) serveAccountRead(writer http.ResponseWriter, request *http.Request, plan environment.RequestPlan, connectionID, operationID string, stamp recording.Stamp) {
	if plan.UsesOriginalAccount() {
		if _, valid := plan.OriginalOrigin(); !valid {
			writeReason(writer, http.StatusUnprocessableEntity, "account_read_ambiguous", "")
			return
		}
	}
	if plan.PreservesOriginalDestination() || plan.UsesOriginalAccount() {
		handler.forwardToOriginalOrigin(writer, request, plan, offlinehold.EgressAuxiliary, plan.Operation().PayloadClass(), connectionID, operationID, nil, stamp)
		return
	}
	if handler.accountReads == nil {
		writeReason(writer, http.StatusServiceUnavailable, "account_read_unavailable", "")
		return
	}
	result, err := handler.accountReads.ReadCaptured(request.Context(), plan, accountoperation.Source{ConnectionID: connectionID, OperationID: operationID, RawQuery: request.URL.RawQuery, ObservationStamp: stamp})
	if err != nil {
		status, reason := http.StatusBadGateway, ReasonCode("account_read_unavailable")
		if errors.Is(err, environment.ErrAccountReadAmbiguous) {
			status, reason = http.StatusUnprocessableEntity, "account_read_ambiguous"
		}
		if errors.Is(err, upstreamservice.ErrHistoryDenied) {
			status, reason = http.StatusForbidden, "account_history_not_allowed"
		}
		if errors.Is(err, upstreamservice.ErrUnsupported) {
			status, reason = http.StatusUnprocessableEntity, "account_read_unsupported"
		}
		writeReason(writer, status, reason, "")
		return
	}
	writer.Header().Set("Content-Type", "application/json")
	writer.Header().Set("Cache-Control", "no-store")
	if result.ETag != "" {
		writer.Header().Set("Etag", result.ETag)
	}
	writer.WriteHeader(http.StatusOK)
	_, _ = writer.Write(result.Body)
}

func rawEvidenceScope(
	capture captureidentity.Reference,
) (rawevidence.ScopeKind, string, error) {
	if err := capture.Validate(); err != nil {
		return "", "", err
	}
	switch capture.Kind {
	case captureidentity.KindManagedRun:
		return rawevidence.ScopeManagedRun, capture.ID, nil
	case captureidentity.KindManualCapture:
		return rawevidence.ScopeManualCapture, capture.ID, nil
	default:
		return "", "", captureidentity.ErrInvalidReference
	}
}

func isWebSocketUpgrade(request *http.Request) bool {
	if request == nil ||
		!strings.EqualFold(
			strings.TrimSpace(request.Header.Get("Upgrade")),
			"websocket",
		) {
		return false
	}
	for _, value := range request.Header.Values("Connection") {
		for _, token := range strings.Split(value, ",") {
			if strings.EqualFold(strings.TrimSpace(token), "upgrade") {
				return true
			}
		}
	}
	return false
}

func (handler *Handler) serveSemantic(
	writer http.ResponseWriter,
	request *http.Request,
	admission captureadmission.Admission,
	plan environment.RequestPlan,
	exchangeID string,
	body []byte,
	observation transportprofile.Observation,
	audit *connectionevent.Connection,
	bodyLease *exchange.BodyLease,
) {
	operationPlan := plan.Operation()
	operation, err := exchange.NewClientOperationEvidence(
		operationPlan.ID(),
		operationPlan.Revision(),
		request.Method,
		request.URL.Path,
		request.URL.RawQuery,
	)
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonRequestBodyInvalid, "")
		return
	}
	clientProtocol, err := downstreamProtocolOf(request)
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonRequestBodyInvalid, "")
		return
	}
	requestOptions := []exchange.ClientRequestOption{
		exchange.WithOriginalHeaders(request.Header),
		// Every identity is generated independently; association travels as
		// typed references rather than as a delimiter-joined string.
		exchange.WithIngressCorrelation(admission, audit.ID()),
		exchange.WithObservationStamp(audit.ObservationStamp()),
	}
	if bodyLease != nil {
		requestOptions = append(requestOptions, exchange.WithBodyLease(bodyLease))
	}
	if observation.Available() {
		requestOptions = append(
			requestOptions,
			exchange.WithClientHelloObservation(observation),
		)
	}
	if evidence := clientProtocolEvidenceFromHeaders(request.Header, plan.ProtocolPlan().ClientDialect()); len(evidence) != 0 {
		requestOptions = append(
			requestOptions,
			exchange.WithClientProtocolEvidence(evidence),
		)
	}
	if beta := strings.Join(request.Header.Values("Anthropic-Beta"), ","); beta != "" {
		requestOptions = append(
			requestOptions,
			exchange.WithAnthropicBetaHeader(beta),
		)
	}
	userAgents := request.Header.Values("User-Agent")
	if len(userAgents) > 1 || (len(userAgents) == 1 && userAgents[0] == "") {
		writeReason(writer, http.StatusBadRequest, ReasonRequestBodyInvalid, "")
		return
	}
	if len(userAgents) == 1 {
		requestOptions = append(
			requestOptions,
			exchange.WithClientUserAgent(userAgents[0]),
		)
	}
	clientRequest, err := exchange.NewClientRequest(
		exchangeID,
		plan,
		operation,
		body,
		replayClassOf(operationPlan.ReplayClass()),
		clientProtocol,
		requestOptions...,
	)
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonRequestBodyInvalid, "")
		return
	}
	rawContext, rawContextErr := clientRequest.RawEvidenceContext()
	if rawContextErr != nil {
		handler.reportRawEvidenceFailure(fmt.Errorf(
			"construct client Raw evidence context: %w", rawContextErr,
		))
		rawContext = rawevidence.Context{Recording: rawevidence.RecordingOff}
	}
	rawEnabled := handler.rawEvidence != nil &&
		rawContext.Recording != rawevidence.RecordingOff
	if rawEnabled {
		if err := handler.observeClientIngress(request, rawContext, body); err != nil {
			handler.reportRawEvidenceFailure(fmt.Errorf(
				"record client ingress Raw evidence: %w", err,
			))
			// Do not make a second best-effort write for this response when the
			// ingress writer is already degraded. Semantic traffic and the core
			// Activity/Egress audit remain authoritative and continue normally.
			rawContext = rawevidence.Context{Recording: rawevidence.RecordingOff}
		}
	}
	downstream := newHTTPDownstream(writer, httpDownstreamOptions{
		responsesDataKeepalive: responsesDataKeepaliveFor(plan, admission),
		ClientDialect:          plan.ProtocolPlan().ClientDialect(),
		Observer:               handler.rawEvidence,
		ObservationLimit:       handler.rawTimeout,
		MaximumBodyBytes:       handler.rawBodyBytes,
		Context:                rawContext,
		Scheme:                 requestScheme(request),
		Authority:              request.Host,
		Path:                   request.URL.EscapedPath(),
		RawQuery:               request.URL.RawQuery,
	})
	_, err = handler.exchanges.Execute(
		request.Context(),
		clientRequest,
		downstream,
	)
	// The per-request destination and credential decision belong to the
	// EgressAttempt the provider transport records. Writing them back onto the
	// connection would leave only the last request's answer on a persistent
	// connection carrying several.
	if err != nil && !downstream.Begun() {
		if writeErr := writeExchangeFailureDownstream(
			request.Context(),
			downstream,
			plan.ProtocolPlan().ClientDialect(),
			err,
		); writeErr != nil {
			if !downstream.Begun() {
				writeExchangeFailure(writer, plan.ProtocolPlan().ClientDialect(), err)
			}
		}
	}
	if finalizeErr := downstream.Finalize(); finalizeErr != nil {
		handler.reportRawEvidenceFailure(fmt.Errorf(
			"record client downstream raw evidence: %w",
			finalizeErr,
		))
	}
}

// clientProtocolEvidenceFromHeaders extracts only documented, non-secret
// client-native identity headers. Duplicate or malformed optional values are
// omitted instead of rejecting transparent forwarding; Raw HTTP still retains
// the exact wire envelope for operator inspection.
func clientProtocolEvidenceFromHeaders(
	headers http.Header,
	dialect protocolspec.Dialect,
) []protocolcore.ProtocolEvidenceValue {
	type headerSpec struct {
		header string
		name   string
	}
	specs := []headerSpec{
		{header: "X-Claude-Code-Agent-Id", name: "claude.agent_id"},
		{header: "X-Claude-Code-Parent-Agent-Id", name: "claude.parent_agent_id"},
		{header: "X-Claude-Code-Session-Id", name: "claude.session_id"},
	}
	if dialect == protocolspec.DialectOpenAIResponses {
		specs = []headerSpec{
			{header: "Version", name: "codex.cli_version"},
			{header: "Session-Id", name: "openai_responses.session_id"},
			{header: "Thread-Id", name: "openai_responses.thread_id"},
		}
	}
	values := make([]protocolcore.ProtocolEvidenceValue, 0, len(specs))
	for _, spec := range specs {
		raw := headers.Values(spec.header)
		if len(raw) != 1 || raw[0] == "" || strings.TrimSpace(raw[0]) != raw[0] {
			continue
		}
		value := protocolcore.ProtocolEvidenceValue{Name: spec.name, Value: raw[0]}
		if value.Validate() != nil {
			continue
		}
		values = append(values, value)
	}
	return values
}

func (handler *Handler) observeClientIngress(request *http.Request, rawContext rawevidence.Context, body []byte) error {
	if recorder, ok := handler.rawEvidence.(rawevidence.CaptureObserver); ok {
		capture := recorder.Capture(rawevidence.CaptureMetadata{
			Context: rawContext, Layer: rawevidence.LayerClientIngress, Method: request.Method,
			Scheme: requestScheme(request), Authority: request.Host, Path: request.URL.EscapedPath(), RawQuery: request.URL.RawQuery,
			Headers: request.Header, ContentType: request.Header.Get("Content-Type"), ContentEncoding: request.Header.Get("Content-Encoding"),
		}, handler.rawBodyBytes)
		// A nil refused handle neither hashes nor copies the borrowed request body.
		capture.ObserveBytes(body, "")
		capture.Finish(rawevidence.TerminalMetadata{Complete: true})
		return nil
	}
	retained, complete, reason := retainedRawBody(
		body,
		rawContext.Recording,
		handler.rawBodyBytes,
		"request_payload_limit",
	)
	_, err := handler.observeRaw(request.Context(), rawevidence.Observation{
		Context:             rawContext,
		Layer:               rawevidence.LayerClientIngress,
		Method:              request.Method,
		Scheme:              requestScheme(request),
		Authority:           request.Host,
		Path:                request.URL.EscapedPath(),
		RawQuery:            request.URL.RawQuery,
		Headers:             request.Header,
		Body:                retained,
		TotalBodyBytes:      int64(len(body)),
		BodySHA256:          sha256.Sum256(body),
		DigestAvailable:     true,
		FullDigestAvailable: true,
		Complete:            complete,
		IncompleteReason:    reason,
		Representation:      "http_message",
		ContentType:         request.Header.Get("Content-Type"),
		ContentEncoding:     request.Header.Get("Content-Encoding"),
	})
	return err
}

func retainedRawBody(
	body []byte,
	mode rawevidence.RecordingMode,
	maximum int,
	reason string,
) ([]byte, bool, string) {
	if mode != rawevidence.RecordingFull {
		if len(body) == 0 {
			return nil, true, ""
		}
		return nil, false, "recording_metadata_only"
	}
	if len(body) <= maximum {
		return body, true, ""
	}
	return body[:maximum], false, reason
}

func (handler *Handler) observeRaw(
	ctx context.Context,
	observation rawevidence.Observation,
) (rawevidence.Watermark, error) {
	operation, cancel := context.WithTimeout(
		context.WithoutCancel(ctx),
		handler.rawTimeout,
	)
	defer cancel()
	return handler.rawEvidence.Observe(operation, observation)
}

func (handler *Handler) reportRawEvidenceFailure(err error) {
	if err == nil {
		return
	}
	reporter, ok := handler.egressAudit.(rawEvidenceFailureReporter)
	if ok {
		reporter.ReportRawEvidenceFailure(err)
	}
}

// connectionSource grades ingress attribution from the evidence the CaptureRun
// actually carries. A digest-verified compound release is the strongest
// evidence a pure proxy can obtain, so it reports `verified`; a run without one
// reports `configured`. Neither is a claim of operating-system process
// identity, which the proxy cannot establish.
// rules is the set in force for one connection. A connection that has already
// been decided is never revisited, and a connection still being decided sees
// one revision whole.
func (handler *Handler) rules() connectionpolicy.RuleSet {
	if handler.policy == nil {
		return connectionpolicy.RuleSet{}
	}
	return handler.policy.Current()
}

func (handler *Handler) decideConnection(
	ctx context.Context,
	source connectionevent.Source,
	sessionKey string,
	host string,
	port uint16,
) (connectionpolicy.Outcome, ReasonCode) {
	outcome := handler.rules().Evaluate(connectionpolicy.Request{Host: host, Port: port})
	reason := ReasonCode(outcome.RuleID)
	if outcome.Decision != connectionpolicy.DecisionAsk {
		return outcome, reason
	}
	resolution := handler.resolveAsk(ctx, outcome, source, sessionKey, host, port)
	if resolution.reason != "" {
		reason = resolution.reason
	}
	return resolution.outcome, reason
}

func connectionSource(admission captureadmission.Admission) connectionevent.Source {
	confidence := connectionevent.SourceConfidenceUnknown
	switch admission.AttributionConfidence() {
	case captureadmission.AttributionVerified:
		confidence = connectionevent.SourceConfidenceVerified
	case captureadmission.AttributionConfigured:
		confidence = connectionevent.SourceConfidenceConfigured
	}
	return connectionevent.Source{
		IngressID:  admission.AdmissionRef(),
		Label:      admission.SourceLabel(),
		Confidence: confidence,
	}
}

func (handler *Handler) denyConnection(
	ctx context.Context,
	audit *connectionevent.Connection,
	source connectionevent.Source,
	reason ReasonCode,
) error {
	return audit.Decide(ctx, connectionevent.DecisionEvidence{
		Source:     source,
		Decision:   connectionevent.DecisionDeny,
		RuleID:     string(reason),
		Decryption: connectionevent.DecryptionNone,
		ErrorClass: string(reason),
	})
}

func (handler *Handler) finishConnectionAudit(
	audit *connectionevent.Connection,
	evidence connectionevent.TerminalEvidence,
) {
	if audit == nil {
		return
	}
	ctx, cancel := context.WithTimeout(
		context.WithoutCancel(handler.ownerContext),
		2*time.Second,
	)
	defer cancel()
	_ = audit.Finish(ctx, evidence)
}

func connectionTerminalOf(err error) (connectionevent.Outcome, string) {
	switch {
	case err == nil:
		return connectionevent.OutcomeCompleted, ""
	case errors.Is(err, context.Canceled),
		errors.Is(err, net.ErrClosed):
		return connectionevent.OutcomeCanceled, "canceled"
	case errors.Is(err, context.DeadlineExceeded):
		return connectionevent.OutcomeFailed, "deadline"
	case strings.Contains(err.Error(), string(ReasonConnectSNIMismatch)):
		return connectionevent.OutcomeFailed, string(ReasonConnectSNIMismatch)
	case strings.Contains(
		err.Error(),
		string(ReasonApplicationProtocolUnavailable),
	):
		return connectionevent.OutcomeFailed,
			string(ReasonApplicationProtocolUnavailable)
	default:
		return connectionevent.OutcomeFailed, string(ReasonMITMUnavailable)
	}
}

func downstreamNextProtos(
	protocols []wireprofile.ApplicationProtocol,
	offered []string,
) ([]string, error) {
	if len(protocols) == 0 || len(protocols) > 2 {
		return nil, errors.New(string(ReasonApplicationProtocolUnavailable))
	}
	seen := make(map[wireprofile.ApplicationProtocol]struct{}, len(protocols))
	next := make([]string, 0, len(protocols))
	compatible := false
	for _, protocol := range protocols {
		if protocol != wireprofile.ApplicationProtocolHTTP1 &&
			protocol != wireprofile.ApplicationProtocolHTTP2 {
			return nil, errors.New(string(ReasonApplicationProtocolUnavailable))
		}
		if _, duplicate := seen[protocol]; duplicate {
			return nil, errors.New(string(ReasonApplicationProtocolUnavailable))
		}
		seen[protocol] = struct{}{}
		next = append(next, string(protocol))
		if len(offered) == 0 && protocol == wireprofile.ApplicationProtocolHTTP1 {
			// A TLS client that omits ALPN is an HTTP/1.1 client. It cannot
			// satisfy an H2-only Environment plan merely because no token was sent.
			compatible = true
		}
		for _, candidate := range offered {
			if candidate == string(protocol) {
				compatible = true
			}
		}
	}
	if !compatible {
		return nil, errors.New(string(ReasonApplicationProtocolUnavailable))
	}
	return next, nil
}

func downstreamProtocolOf(request *http.Request) (wireprofile.ApplicationProtocol, error) {
	if request == nil {
		return "", errors.New(string(ReasonApplicationProtocolUnavailable))
	}
	switch request.ProtoMajor {
	case 1:
		return wireprofile.ApplicationProtocolHTTP1, nil
	case 2:
		return wireprofile.ApplicationProtocolHTTP2, nil
	default:
		return "", errors.New(string(ReasonApplicationProtocolUnavailable))
	}
}

func replayClassOf(class protocolspec.ClientReplayClass) exchange.ReplayClass {
	switch class {
	case protocolspec.ClientReplaySafe:
		return exchange.ReplaySafe
	case protocolspec.ClientReplayIdempotencyKeyed:
		return exchange.ReplayIdempotencyKeyed
	case protocolspec.ClientReplayGenerationCostOnly:
		return exchange.ReplayGenerationCostOnly
	case protocolspec.ClientReplaySideEffectPossible:
		return exchange.ReplaySideEffectPossible
	case protocolspec.ClientReplayNonReplayable:
		return exchange.ReplayNonReplayable
	default:
		return exchange.ReplayUnknown
	}
}

func protocolReasonCode(err error) string {
	switch {
	case errors.Is(err, captureassignment.ErrClientTargetPathNotAllowed):
		return "client_target_path_not_allowed"
	case errors.Is(err, protocolspec.ErrInvalidRequestTarget):
		return "invalid_request_target"
	case errors.Is(err, protocolspec.ErrOperationContractMismatch):
		return "operation_contract_mismatch"
	case errors.Is(err, protocolspec.ErrAmbiguousOperation):
		return "ambiguous_operation"
	case errors.Is(err, protocolspec.ErrOperationNotCatalogued):
		return "operation_not_catalogued"
	default:
		return "environment_request_unavailable"
	}
}

// hijackedConnection preserves bytes the HTTP server read past CONNECT.
// Writes and deadlines still belong to the underlying connection.
type hijackedConnection struct {
	net.Conn
	reader *bufio.Reader
}

func (connection *hijackedConnection) Read(destination []byte) (int, error) {
	if connection.reader.Buffered() > 0 {
		return connection.reader.Read(destination)
	}
	// Subsequent reads must bypass the HTTP server's reader: inner HTTP
	// deadline cancellation must not cancel the outer CONNECT context.
	return connection.Conn.Read(destination)
}

func (connection *hijackedConnection) CloseWrite() error {
	if closer, ok := connection.Conn.(interface{ CloseWrite() error }); ok {
		return closer.CloseWrite()
	}
	return nil
}

type countingConnection struct {
	net.Conn
	bytesRead    atomic.Uint64
	bytesWritten atomic.Uint64
}

func (connection *countingConnection) Read(destination []byte) (int, error) {
	count, err := connection.Conn.Read(destination)
	if count > 0 {
		connection.bytesRead.Add(uint64(count))
	}
	return count, err
}

func (connection *countingConnection) Write(source []byte) (int, error) {
	count, err := connection.Conn.Write(source)
	if count > 0 {
		connection.bytesWritten.Add(uint64(count))
	}
	return count, err
}

// admitsLocalDispatch decides whether a classified request may continue to its
// dispatch arm. Semantic operations enter the model pipeline and are governed
// by the frozen Environment plan. Every other arm forwards to the inbound origin
// with the client's own credentials, so it requires a payload class that
// proves no client payload travels.
func admitsLocalDispatch(
	operation protocolspec.ClientOperationDefinition,
	request *http.Request,
) bool {
	if operation.Kind() == protocolspec.ClientOperationSemantic {
		return true
	}
	return operation.PayloadClass().AllowsOriginalOrigin() && !(operation.BodyKind() == protocolspec.ClientOperationBodyNone && carriesBody(request))
}

// localTokenCounter selects the local token-count arm: the Anthropic
// count_tokens operation on a plan whose destination is upstream and whose
// codec plan crosses dialects, when the Exchange answers counts on that
// route. Same-dialect and Original Destination plans never take it, so their
// count_tokens keeps the payload-class refusal.
func (handler *Handler) localTokenCounter(
	operation protocolspec.ClientOperationDefinition,
	plan environment.RequestPlan,
) (exchange.InputTokenEstimator, bool) {
	codecPlan := plan.CodecPlan()
	if operation.ID().String() != operationcatalog.AnthropicMessagesCountTokensID ||
		!plan.UsesUpstreamDestination() ||
		codecPlan.ClientDialect() == codecPlan.ProviderDialect() {
		return nil, false
	}
	estimator, ok := handler.exchanges.(exchange.InputTokenEstimator)
	if !ok || !estimator.EstimatesInputTokens(plan) {
		return nil, false
	}
	return estimator, true
}

// serveTokenCount answers count_tokens with {"input_tokens": N}. The body is
// read under the same admission as a semantic request and is handed only to
// the Exchange's estimate; no provider or origin request exists, and neither
// Activity, content nor Raw ingress evidence is recorded for it.
func (handler *Handler) serveTokenCount(
	writer http.ResponseWriter,
	request *http.Request,
	admission captureadmission.Admission,
	plan environment.RequestPlan,
	audit *connectionevent.Connection,
	estimator exchange.InputTokenEstimator,
) {
	operation := plan.Operation()
	dialect := plan.ProtocolPlan().ClientDialect()
	var bodyLease *exchange.BodyLease
	if handler.bodyAdmission != nil {
		if err := handler.bodyAdmission.CheckPlan(plan); err != nil {
			writeReason(writer, http.StatusRequestEntityTooLarge, ReasonRequestBodyInvalid, "")
			return
		}
		lease, err := handler.bodyAdmission.AcquirePlan(request.Context(), plan)
		if err != nil {
			writeReason(writer, http.StatusServiceUnavailable, ReasonProxyStopping, "")
			return
		}
		bodyLease = lease
		defer bodyLease.Release()
		defer joinBodyCancellation(request.Context(), request.Body)()
	}
	body, err := readBounded(request.Body, operation.MaxBodyBytes())
	if err != nil {
		writeReason(writer, http.StatusRequestEntityTooLarge, ReasonRequestBodyInvalid, "")
		return
	}
	requestID, err := handler.exchangeIDs.NewExchangeID(request.Context())
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonProxyStopping, "")
		return
	}
	evidence, err := exchange.NewClientOperationEvidence(
		operation.ID(), operation.Revision(), request.Method, request.URL.Path, request.URL.RawQuery,
	)
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonRequestBodyInvalid, "")
		return
	}
	clientProtocol, err := downstreamProtocolOf(request)
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonRequestBodyInvalid, "")
		return
	}
	options := []exchange.ClientRequestOption{
		exchange.WithOriginalHeaders(request.Header),
		exchange.WithIngressCorrelation(admission, audit.ID()),
	}
	if bodyLease != nil {
		options = append(options, exchange.WithBodyLease(bodyLease))
	}
	if values := clientProtocolEvidenceFromHeaders(request.Header, dialect); len(values) != 0 {
		options = append(options, exchange.WithClientProtocolEvidence(values))
	}
	countRequest, err := exchange.NewClientRequest(
		requestID, plan, evidence, body, replayClassOf(operation.ReplayClass()), clientProtocol, options...,
	)
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonRequestBodyInvalid, "")
		return
	}
	tokens, err := estimator.EstimateInputTokens(request.Context(), countRequest)
	if err != nil {
		writeExchangeFailure(writer, dialect, err)
		return
	}
	writer.Header().Set("Content-Type", "application/json")
	writer.Header().Set("Cache-Control", "no-store")
	writer.WriteHeader(http.StatusOK)
	_ = json.NewEncoder(writer).Encode(struct {
		InputTokens int `json:"input_tokens"`
	}{InputTokens: tokens})
}

func carriesBody(request *http.Request) bool {
	if request == nil {
		return false
	}
	switch request.Method {
	case http.MethodPost, http.MethodPut, http.MethodPatch:
		return true
	}
	if request.ContentLength != 0 {
		return true
	}
	return len(request.TransferEncoding) > 0
}

// serveAgentProbe forwards a catalogued no-payload probe to the inbound
// origin. It re-proves admission so the arm stays closed even if a future
// caller reaches it without passing the dispatch gate.
func (handler *Handler) serveAgentProbe(
	writer http.ResponseWriter,
	request *http.Request,
	plan environment.RequestPlan,
	connectionID string,
	requestID string,
	body []byte,
	stamp recording.Stamp,
) {
	operation := plan.Operation()
	if !admitsLocalDispatch(operation, request) {
		writeDialectReason(
			writer,
			plan.ProtocolPlan().ClientDialect(),
			http.StatusUnprocessableEntity,
			ReasonEnvironmentOperationUnsupported,
		)
		return
	}
	handler.forwardToOriginalOrigin(
		writer,
		request,
		plan,
		offlinehold.EgressAuxiliary,
		operation.PayloadClass(),
		connectionID,
		requestID,
		body, stamp,
	)
}

func (handler *Handler) serveOriginal(
	writer http.ResponseWriter,
	request *http.Request,
	plan environment.RequestPlan,
	connectionID string,
	requestID string,
	body []byte,
	stamp recording.Stamp,
) {
	operation := plan.Operation()
	if !admitsLocalDispatch(operation, request) {
		writeDialectReason(
			writer,
			plan.ProtocolPlan().ClientDialect(),
			http.StatusUnprocessableEntity,
			ReasonEnvironmentOperationUnsupported,
		)
		return
	}
	handler.forwardToOriginalOrigin(
		writer,
		request,
		plan,
		offlinehold.EgressOpaque,
		operation.PayloadClass(),
		connectionID,
		requestID,
		body, stamp,
	)
}

func (handler *Handler) forwardToOriginalOrigin(
	writer http.ResponseWriter,
	request *http.Request,
	plan environment.RequestPlan,
	kind offlinehold.EgressKind,
	payloadClass protocolspec.OperationPayloadClass,
	connectionID string,
	requestID string,
	body []byte,
	stamp recording.Stamp,
) {
	// The egress identity and the original-request identity are generated
	// independently; the association travels as typed references.
	egressID, err := handler.exchangeIDs.NewExchangeID(request.Context())
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonProxyStopping, "")
		return
	}
	resolved, err := plan.ResolvedEgress()
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonOriginalEgressFailed, "")
		return
	}
	origin, valid := plan.OriginalOperationOrigin()
	if !valid {
		writeReason(writer, http.StatusUnprocessableEntity, ReasonEnvironmentOperationUnsupported, "")
		return
	}
	frozen, err := originaltransport.NewRequest(originaltransport.RequestOptions{
		ObservationStamp: stamp,
		ResolvedEgress:   resolved,
		RequestID:        egressID,
		ConnectionID:     connectionID,
		ParentID:         requestID,
		Kind:             kind,
		Origin:           origin,
		Method:           request.Method,
		Path:             request.URL.Path,
		RawQuery:         request.URL.RawQuery,
		Headers:          request.Header,
		Body:             body,
		PayloadClass:     payloadClass,
		EgressPolicy:     resolved.Profile().Policy,
	})
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonRequestBodyInvalid, "")
		return
	}
	response, err := handler.original.Do(request.Context(), frozen)
	if err != nil {
		writeReason(writer, http.StatusBadGateway, ReasonOriginalEgressFailed, "")
		return
	}
	defer response.Body.Close()
	copyResponseHeaders(writer.Header(), response.Header)
	writer.WriteHeader(response.StatusCode)
	_, _ = io.Copy(writer, response.Body)
}

func (handler *Handler) begin() (*operation, error) {
	handler.mu.Lock()
	defer handler.mu.Unlock()
	if !handler.accepting {
		return nil, ErrProxyStopping
	}
	active := &operation{}
	handler.active[active] = struct{}{}
	handler.signalLocked()
	return active, nil
}

func (handler *Handler) finish(active *operation) {
	handler.mu.Lock()
	delete(handler.active, active)
	release := active.retainedRelease
	handler.signalLocked()
	handler.mu.Unlock()
	// This is the last ServeHTTP defer: socket, inner handlers, leases, and the
	// connection terminal have all finished before an authority change can join.
	if release != nil {
		release()
	}
}

func (handler *Handler) attachConnection(
	active *operation,
	connection net.Conn,
) bool {
	handler.mu.Lock()
	defer handler.mu.Unlock()
	if !handler.accepting || active.withdrawn {
		return false
	}
	if _, exists := handler.active[active]; !exists {
		return false
	}
	active.connection = connection
	return true
}

// attachCancellation gives a raw HTTP forward the same shutdown owner as an
// attached connection, including while it waits for an upload or a dial.
func (handler *Handler) attachCancellation(active *operation, cancel context.CancelFunc) bool {
	handler.mu.Lock()
	defer handler.mu.Unlock()
	if !handler.accepting || active.withdrawn {
		return false
	}
	if _, exists := handler.active[active]; !exists {
		return false
	}
	active.cancel = cancel
	return true
}

// withdraw fences later attachment under the same mutex used by shutdown.
func (handler *Handler) withdraw(active *operation) {
	handler.mu.Lock()
	active.withdrawn = true
	cancel, connection := active.cancel, active.connection
	handler.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	if connection != nil {
		_ = connection.Close()
	}
}

func (handler *Handler) BeginShutdown() {
	if handler == nil {
		return
	}
	handler.mu.Lock()
	if !handler.accepting {
		handler.mu.Unlock()
		return
	}
	handler.accepting = false
	connections := make([]net.Conn, 0, len(handler.active))
	cancellations := make([]context.CancelFunc, 0, len(handler.active))
	for active := range handler.active {
		if active.cancel != nil {
			cancellations = append(cancellations, active.cancel)
		}
		if active.connection != nil {
			connections = append(connections, active.connection)
		}
	}
	handler.signalLocked()
	handler.mu.Unlock()
	for _, cancel := range cancellations {
		cancel()
	}
	for _, connection := range connections {
		_ = connection.Close()
	}
}

func (handler *Handler) Drain(ctx context.Context) error {
	if handler == nil {
		return nil
	}
	if ctx == nil {
		return errors.New("loopback proxy drain context is nil")
	}
	handler.mu.Lock()
	for len(handler.active) != 0 {
		changed := handler.changed
		handler.mu.Unlock()
		select {
		case <-changed:
		case <-ctx.Done():
			return fmt.Errorf("drain loopback proxy connections: %w", ctx.Err())
		}
		handler.mu.Lock()
	}
	handler.mu.Unlock()
	return nil
}

func (handler *Handler) Shutdown(ctx context.Context) error {
	if handler == nil {
		return nil
	}
	if handler.stopOwner != nil {
		handler.stopOwner()
	}
	handler.BeginShutdown()
	return handler.Drain(ctx)
}

func (handler *Handler) signalLocked() {
	close(handler.changed)
	handler.changed = make(chan struct{})
}

func consumeProxyAuthorization(header http.Header) (string, error) {
	values := header.Values("Proxy-Authorization")
	header.Del("Proxy-Authorization")
	header.Del("Proxy-Connection")
	if len(values) != 1 {
		return "", errors.New("one proxy authorization value is required")
	}
	parts := strings.SplitN(values[0], " ", 2)
	if len(parts) != 2 ||
		!strings.EqualFold(parts[0], "Basic") ||
		parts[1] == "" ||
		strings.ContainsAny(parts[1], " \t\r\n") {
		return "", errors.New("proxy authorization scheme is invalid")
	}
	decoded, err := base64.StdEncoding.DecodeString(parts[1])
	if err != nil {
		return "", err
	}
	username, password, found := strings.Cut(string(decoded), ":")
	if !found || username != captureadmission.ProxyUsername || password == "" ||
		strings.Contains(password, ":") {
		return "", errors.New("proxy authorization credentials are invalid")
	}
	return password, nil
}

func authorizeCaptureAdmission(
	ctx context.Context,
	authorizer captureadmission.Authorizer,
	rawCredential string,
) (captureadmission.Admission, error) {
	if authorizer == nil {
		return captureadmission.Admission{},
			captureadmission.ErrCredentialRejected
	}
	credential, err := captureadmission.NewProxyCredential(rawCredential)
	if err != nil {
		return captureadmission.Admission{}, err
	}
	admission, err := authorizer.Authorize(ctx, credential)
	if err != nil {
		return captureadmission.Admission{}, err
	}
	if err := admission.Validate(); err != nil {
		return captureadmission.Admission{}, errors.Join(
			captureadmission.ErrCredentialRejected,
			err,
		)
	}
	return admission, nil
}

func connectOrigin(authority string) (originidentity.ClientOrigin, string, error) {
	host, port, err := splitAuthority(authority)
	if err != nil {
		return originidentity.ClientOrigin{}, "", err
	}
	origin, err := originidentity.ParseClientOrigin(
		"https://" + net.JoinHostPort(host, strconv.Itoa(int(port))),
	)
	if err != nil {
		return originidentity.ClientOrigin{}, "", err
	}
	return origin, origin.Host(), nil
}

// splitAuthority canonicalizes case and a root dot, and refuses everything
// else. RFC 3986 makes a host case-insensitive and a trailing dot is the root
// form of the same name, so either maps a name only onto itself. Any other
// spelling, including non-ASCII text a resolver would IDNA-map to a different
// name, is rejected so policy, audit and the dialer see one host.
func splitAuthority(authority string) (string, uint16, error) {
	host, portText, err := net.SplitHostPort(authority)
	if err != nil || host == "" || portText == "" {
		return "", 0, errors.New("CONNECT authority must contain host and port")
	}
	host = canonicalCONNECTHost(host)
	if host == "" {
		return "", 0, errors.New("CONNECT host is invalid")
	}
	port, err := strconv.ParseUint(portText, 10, 16)
	if err != nil || port == 0 {
		return "", 0, errors.New("CONNECT port is invalid")
	}
	return host, uint16(port), nil
}

// canonicalCONNECTHost returns the one host string used for connection
// policy, audit and dialing, or "" when the authority is not already in that
// form. HTTP authorities carry internationalized names in ASCII (punycode);
// accepting anything a later IDNA mapping could turn into another name would
// let a policy match one host while the dialer resolves a different one.
func canonicalCONNECTHost(host string) string {
	// A single trailing dot is the DNS root label. More than one, or a dot
	// alone, is not a name.
	host = strings.TrimSuffix(host, ".")
	if address, err := netip.ParseAddr(host); err == nil {
		if address.Zone() != "" {
			return ""
		}
		return address.String()
	}
	host = strings.ToLower(host)
	if host == "" || len(host) > 253 {
		return ""
	}
	for _, label := range strings.Split(host, ".") {
		if label == "" || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return ""
		}
		for index := 0; index < len(label); index++ {
			character := label[index]
			if (character < 'a' || character > 'z') &&
				(character < '0' || character > '9') && character != '-' {
				return ""
			}
		}
	}
	return host
}

func authorityMatches(authority string, origin originidentity.ProviderOrigin) bool {
	host, port, err := splitAuthority(authority)
	if err != nil {
		// Host may omit the destination scheme's default port, independently
		// of whether the client reached the Runtime Server over TLS.
		defaultPort := "443"
		if origin.Scheme() == "http" {
			defaultPort = "80"
		}
		host = authority
		if strings.HasPrefix(host, "[") && strings.HasSuffix(host, "]") {
			host = host[1 : len(host)-1]
			address, parseErr := netip.ParseAddr(host)
			if parseErr != nil || !address.Is6() {
				return false
			}
		} else if strings.ContainsAny(host, ":[]") {
			return false
		}
		host, port, err = splitAuthority(net.JoinHostPort(host, defaultPort))
		if err != nil {
			return false
		}
	}
	return host == origin.Host() && port == origin.Port()
}

func requestScheme(request *http.Request) string {
	if request != nil && request.URL != nil && request.URL.IsAbs() {
		return request.URL.Scheme
	}
	if request != nil && request.TLS != nil {
		return "https"
	}
	return "http"
}

// sniMatches compares canonically: RFC 6066 server names are case-insensitive
// and may carry the DNS root label.
func sniMatches(expected, actual string) bool {
	if address := net.ParseIP(expected); address != nil {
		return actual == ""
	}
	return canonicalCONNECTHost(actual) == expected
}

func writeConnectEstablished(buffered *bufio.ReadWriter) error {
	if _, err := buffered.WriteString(
		"HTTP/1.1 200 Connection Established\r\n\r\n",
	); err != nil {
		return err
	}
	return buffered.Flush()
}

func writeReason(
	writer http.ResponseWriter,
	status int,
	reason ReasonCode,
	detail string,
) {
	writer.Header().Set("Content-Type", "application/json")
	writer.Header().Set("Cache-Control", "no-store")
	payload := struct {
		ReasonCode ReasonCode `json:"reasonCode"`
		DetailCode string     `json:"detailCode,omitempty"`
	}{
		ReasonCode: reason,
		DetailCode: detail,
	}
	writer.WriteHeader(status)
	_ = json.NewEncoder(writer).Encode(payload)
}

// The cleanup joins an entered callback; cancellation alone is not drainage.
func joinBodyCancellation(ctx context.Context, body io.Closer) func() {
	if body == nil {
		return func() {}
	}
	return joinCancellation(ctx, func() { _ = body.Close() })
}

func joinCancellation(ctx context.Context, cancel func()) func() {
	closed := make(chan struct{})
	stop := context.AfterFunc(ctx, func() { defer close(closed); cancel() })
	return func() {
		if !stop() {
			<-closed
		}
	}
}

func readBounded(reader io.Reader, limit int64) ([]byte, error) {
	if reader == nil {
		return nil, nil
	}
	data, err := io.ReadAll(io.LimitReader(reader, limit+1))
	if err != nil {
		return nil, err
	}
	if int64(len(data)) > limit {
		return nil, errors.New("request body exceeds frozen operation limit")
	}
	return data, nil
}

// exchangeStatus chooses the client status of an Exchange failure. A native
// error of the client's own dialect may name the status its rendering needs,
// for example 400 for a recovery token the client matches only on 400 (design
// 8.3); only a composed path's client side renders one, so every other
// failure keeps the status of its reason.
func exchangeStatus(dialect protocolspec.Dialect, err error) int {
	var failure *exchange.Failure
	if errors.As(err, &failure) {
		if status := failure.NativeError.ClientStatus(dialect); status != 0 {
			return status
		}
	}
	switch exchange.ReasonOf(err) {
	case exchange.ReasonInvalidExchangeRequest:
		return http.StatusBadRequest
	case exchange.ReasonUnsupportedClientInput, exchange.ReasonCyberAccessProgramUnavailable:
		return http.StatusUnprocessableEntity
	case exchange.ReasonProviderStatusRejected:
		// Keep the provider's retry signal intact. In particular, Anthropic uses
		// 529 for overload; rewriting it to 502 changes SDK retry behavior and
		// falsely attributes the failure to ViberMate. The response body remains
		// the fixed, non-echoing dialect envelope written by
		// writeExchangeFailure.
		if status := exchange.ProviderStatusOf(err); status >= 400 && status <= 599 {
			return status
		}
		return http.StatusBadGateway
	case exchange.ReasonProviderCredentialUnavailable:
		// The client reached the selected managed route, but that route cannot
		// authenticate its provider attempt. Reporting a generic gateway failure
		// asks SDKs to retry an operator configuration error and hides the action
		// the user needs to take.
		return http.StatusUnauthorized
	case exchange.ReasonEnvironmentPlanInvalid,
		exchange.ReasonCyberDiscoveryUnavailable,
		exchange.ReasonExchangeRuntimeStopping,
		exchange.ReasonToolDecisionUnavailable:
		return http.StatusServiceUnavailable
	default:
		return http.StatusBadGateway
	}
}

func copyResponseHeaders(destination, source http.Header) {
	clean := source.Clone()
	hopbyhop.RemoveConnectionNamed(clean)
	for _, name := range []string{
		"Connection",
		"Proxy-Authenticate",
		"Proxy-Authorization",
		"Proxy-Connection",
		"Keep-Alive",
		"Te",
		"Trailer",
		"Transfer-Encoding",
		"Upgrade",
	} {
		clean.Del(name)
	}
	for name, values := range clean {
		for _, value := range values {
			destination.Add(name, value)
		}
	}
}

type httpDownstreamOptions struct {
	responsesDataKeepalive bool
	ClientDialect          protocolspec.Dialect
	Observer               rawevidence.Observer
	ObservationLimit       time.Duration
	MaximumBodyBytes       int
	Context                rawevidence.Context
	Scheme                 string
	Authority              string
	Path                   string
	RawQuery               string
}

type httpDownstream struct {
	capture          *rawevidence.CaptureBuffer
	bounded          bool
	writer           http.ResponseWriter
	options          httpDownstreamOptions
	mode             exchange.ResponseMode
	begun            bool
	status           int
	headers          http.Header
	hash             hash.Hash
	body             []byte
	total            int64
	frames           []rawevidence.Frame
	once             sync.Once
	rawErr           error
	keepaliveWire    []byte
	keepaliveErr     error
	keepaliveStopped bool
}

func newHTTPDownstream(
	writer http.ResponseWriter,
	options httpDownstreamOptions,
) *httpDownstream {
	maximum := options.MaximumBodyBytes
	if options.Context.Recording != rawevidence.RecordingFull {
		maximum = 0
	}
	downstream := &httpDownstream{
		writer:  writer,
		options: options,

		keepaliveWire: []byte(": keepalive\n\n"),
	}
	_, downstream.bounded = options.Observer.(rawevidence.CaptureObserver)
	if !downstream.bounded {
		downstream.hash = sha256.New()
		downstream.body = make([]byte, 0, min(maximum, 32<<10))
	}
	if options.responsesDataKeepalive {
		downstream.keepaliveWire, downstream.keepaliveErr = openairesponses.EncodeKeepalive()
	}
	return downstream
}

// Compatibility is selected from the frozen CLIENT contract, never the
// selected provider origin or untrusted client-identifying headers. On
// /v1/responses the data frame needs a keepalive basis from the admission:
// exact release evidence, or a run the Runtime recognized as Codex by its
// publisher's signature (ADR 0026).
func responsesDataKeepaliveFor(plan environment.RequestPlan, admission captureadmission.Admission) bool {
	if admission.Validate() != nil || plan.ProtocolPlan().ClientDialect() != protocolspec.DialectOpenAIResponses {
		return false
	}
	op := plan.Operation()
	methods := op.Methods()
	if op.ClientDialect() != protocolspec.DialectOpenAIResponses || op.Kind() != protocolspec.ClientOperationSemantic || op.Transport() != protocolspec.ClientOperationTransportHTTP || op.PathMatch() != protocolspec.ClientOperationPathExact || len(methods) != 1 || methods[0] != http.MethodPost {
		return false
	}
	origin := plan.Endpoint().ClientOrigin()
	if origin.Validate() != nil {
		return false
	}
	if op.ID().String() == operationcatalog.OpenAICodexResponsesCreateID && op.PathPattern() == "/backend-api/codex/responses" {
		return origin.Host() == "chatgpt.com" && origin.Port() == 443
	}
	return op.ID().String() == operationcatalog.OpenAIResponsesCreateID && op.PathPattern() == "/v1/responses" && admission.ProtectionBasis(clientadapter.FeatureResponsesDataKeepalive) != clientadapter.ProtectionNone
}

func (downstream *httpDownstream) Begin(
	ctx context.Context,
	envelope exchange.ResponseEnvelope,
) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	if downstream.begun {
		return errors.New("downstream response already began")
	}
	mode := envelope.Mode()
	if mode != exchange.ResponseModeJSON &&
		mode != exchange.ResponseModeEventStream {
		return errors.New("downstream response mode is invalid")
	}
	if envelope.StatusCode() < 200 || envelope.StatusCode() > 599 {
		return errors.New("downstream status code is invalid")
	}
	downstream.mode = mode
	downstream.begun = true
	downstream.status = envelope.StatusCode()
	downstream.headers = envelope.Headers()
	if recorder, ok := downstream.options.Observer.(rawevidence.CaptureObserver); ok {
		downstream.capture = recorder.Capture(rawevidence.CaptureMetadata{
			Context:         downstream.options.Context,
			Layer:           rawevidence.LayerClientDownstream,
			StatusCode:      downstream.status,
			Scheme:          downstream.options.Scheme,
			Authority:       downstream.options.Authority,
			Path:            downstream.options.Path,
			RawQuery:        downstream.options.RawQuery,
			Headers:         downstream.headers,
			ContentType:     downstream.headers.Get("Content-Type"),
			ContentEncoding: downstream.headers.Get("Content-Encoding"),
		}, downstream.options.MaximumBodyBytes)
	}
	copyResponseHeaders(downstream.writer.Header(), downstream.headers)
	downstream.writer.WriteHeader(envelope.StatusCode())
	if mode == exchange.ResponseModeEventStream {
		if flusher, ok := downstream.writer.(http.Flusher); ok {
			flusher.Flush()
		}
	}
	return nil
}

func (downstream *httpDownstream) Write(
	ctx context.Context,
	data []byte,
) (int, error) {
	return downstream.write(ctx, data, rawevidence.FrameData)
}

func (downstream *httpDownstream) write(
	ctx context.Context,
	data []byte,
	kind rawevidence.FrameKind,
) (int, error) {
	if err := ctx.Err(); err != nil {
		return 0, err
	}
	if !downstream.begun {
		return 0, errors.New("downstream response did not begin")
	}
	count, err := downstream.writer.Write(data)
	if count < 0 || count > len(data) {
		return 0, fmt.Errorf(
			"downstream response writer returned invalid byte count %d for %d bytes",
			count,
			len(data),
		)
	}
	if count > 0 && downstream.bounded {
		downstream.capture.ObserveBytes(data[:count], kind)
	}
	if count > 0 && !downstream.bounded {
		committed := data[:count]
		_, _ = downstream.hash.Write(committed)
		downstream.total += int64(count)
		maximum := downstream.options.MaximumBodyBytes
		if downstream.options.Context.Recording != rawevidence.RecordingFull {
			maximum = 0
		}
		remaining := maximum - len(downstream.body)
		if remaining > 0 {
			retained := min(remaining, count)
			offset := int64(len(downstream.body))
			downstream.body = append(downstream.body, committed[:retained]...)
			downstream.frames = append(downstream.frames, rawevidence.Frame{
				Kind: kind, Offset: offset, Length: int64(retained),
			})
		}
	}
	if downstream.mode == exchange.ResponseModeEventStream {
		if kind == rawevidence.FrameKeepalive {
			if flushErr := flushKeepalive(downstream.writer); flushErr != nil {
				err = errors.Join(err, flushErr)
			}
		} else if flusher, ok := downstream.writer.(http.Flusher); ok {
			flusher.Flush()
		}
	}
	return count, err
}

// Absence of flushing is a supported no-op. An implemented FlushError may
// itself return ErrNotSupported (or join it with a connection failure), so its
// result cannot be used to infer that the capability was absent.
func flushKeepalive(writer http.ResponseWriter) error {
	for {
		switch current := writer.(type) {
		case interface{ FlushError() error }:
			return current.FlushError()
		case http.Flusher:
			current.Flush()
			return nil
		case interface{ Unwrap() http.ResponseWriter }:
			writer = current.Unwrap()
		default:
			return nil
		}
	}
}

func (downstream *httpDownstream) Keepalive(ctx context.Context) error {
	if downstream.keepaliveStopped {
		return errors.New("terminal downstream cannot accept a keepalive")
	}
	if !downstream.begun ||
		downstream.mode != exchange.ResponseModeEventStream {
		return errors.New("only a begun event stream accepts a keepalive")
	}
	if downstream.keepaliveErr != nil {
		return downstream.keepaliveErr
	}
	wire := downstream.keepaliveWire
	count, err := downstream.write(
		ctx,
		wire,
		rawevidence.FrameKeepalive,
	)
	if err != nil {
		return err
	}
	if count != len(wire) {
		return io.ErrShortWrite
	}
	return nil
}

func (downstream *httpDownstream) Abort(
	ctx context.Context,
	notice exchange.FailureNotice,
) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	if !downstream.begun || downstream.mode != exchange.ResponseModeEventStream {
		return errors.New("only a begun event stream can abort in band")
	}
	encoded, err := encodeExchangeStreamFailure(downstream.options.ClientDialect, notice)
	if err != nil {
		return err
	}
	written, err := downstream.write(ctx, encoded, rawevidence.FrameAbort)
	if err == nil && written != len(encoded) {
		return io.ErrShortWrite
	}
	return err
}

func (downstream *httpDownstream) Begun() bool {
	return downstream.begun
}

func (downstream *httpDownstream) Finalize() error {
	downstream.once.Do(func() {
		downstream.keepaliveStopped = true
		if downstream.options.Observer == nil ||
			downstream.options.Context.Recording == rawevidence.RecordingOff ||
			!downstream.begun {
			return
		}
		if downstream.bounded {
			downstream.capture.Finish(rawevidence.TerminalMetadata{Complete: true})
			return
		}
		var digest [sha256.Size]byte
		copy(digest[:], downstream.hash.Sum(nil))
		complete := downstream.total == int64(len(downstream.body))
		reason := ""
		if !complete {
			reason = "response_payload_limit"
			if downstream.options.Context.Recording == rawevidence.RecordingMetadataOnly {
				reason = "recording_metadata_only"
			}
		}
		operation, cancel := context.WithTimeout(
			context.Background(),
			downstream.options.ObservationLimit,
		)
		defer cancel()
		_, downstream.rawErr = downstream.options.Observer.Observe(
			operation,
			rawevidence.Observation{
				Context:             downstream.options.Context,
				Layer:               rawevidence.LayerClientDownstream,
				StatusCode:          downstream.status,
				Scheme:              downstream.options.Scheme,
				Authority:           downstream.options.Authority,
				Path:                downstream.options.Path,
				RawQuery:            downstream.options.RawQuery,
				Headers:             downstream.headers.Clone(),
				Body:                downstream.body,
				TotalBodyBytes:      downstream.total,
				BodySHA256:          digest,
				DigestAvailable:     true,
				FullDigestAvailable: true,
				Frames:              downstream.frames,
				Complete:            complete,
				IncompleteReason:    reason,
				Representation:      "http_message",
				ContentType:         downstream.headers.Get("Content-Type"),
				ContentEncoding:     downstream.headers.Get("Content-Encoding"),
			},
		)
	})
	return downstream.rawErr
}

// serveBlindTunnel forwards a connection the selected Environment does not
// intercept. It terminates no TLS, reads no request, and records only
// counts, so nothing it carries can reach a record. It reports whether the
// connection audit already reached a terminal.
func (handler *Handler) serveBlindTunnel(
	writer http.ResponseWriter,
	request *http.Request,
	active *operation,
	audit *connectionevent.Connection,
	source connectionevent.Source,
	policy connectionpolicy.Outcome,
	authority string,
	host string,
	port uint16,
	snapshot environment.EnvironmentSnapshot,
) bool {
	if handler.blindTunnels == nil {
		if handler.denyConnection(
			request.Context(),
			audit,
			source,
			ReasonClientEndpointNotConfigured,
		) != nil {
			writeReason(
				writer,
				http.StatusServiceUnavailable,
				ReasonConnectionAuditUnavailable,
				"",
			)
			return false
		}
		writeReason(
			writer,
			http.StatusForbidden,
			ReasonClientEndpointNotConfigured,
			"",
		)
		return true
	}
	decision := connectionevent.DecisionEvidence{
		Source: source, Decision: connectionevent.DecisionAllow,
		RuleID: policy.RuleID, RouteHost: host,
		EnvironmentID: snapshot.ID(), EnvironmentName: snapshot.Name(),
		EnvironmentRevision: snapshot.Revision(),
		Decryption:          connectionevent.DecryptionBlind,
	}
	if policy.Revision != 0 {
		decision.EgressScope = connectionevent.EgressScopeNetwork
		decision.EgressSource = connectionevent.EgressSourceNetworkDefault
		decision.EgressPolicyRevision = policy.Revision
	}
	if err := audit.Decide(
		request.Context(),
		decision,
	); err != nil {
		writeReason(
			writer,
			http.StatusServiceUnavailable,
			ReasonConnectionAuditUnavailable,
			"",
		)
		return false
	}
	connectionTerminal := connectionevent.TerminalEvidence{
		Outcome:    connectionevent.OutcomeFailed,
		ErrorClass: blindTunnelFailureClass,
	}
	defer func() {
		handler.finishConnectionAudit(audit, connectionTerminal)
	}()

	resolved, err := handler.resolveBlindEgress(request.Context())
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonBlindTunnelFailed, "")
		return true
	}
	egressID, err := handler.exchangeIDs.NewExchangeID(request.Context())
	if err != nil {
		_, connectionTerminal.Outcome, connectionTerminal.ErrorClass =
			blindTunnelTerminal(err)
		writeReason(writer, http.StatusServiceUnavailable, ReasonProxyStopping, "")
		return true
	}
	actionLease, err := handler.blindTunnels.BeginAction(
		request.Context(),
		offlinehold.ActionRequest{ActionID: egressID},
	)
	if err != nil {
		_, connectionTerminal.Outcome, connectionTerminal.ErrorClass =
			blindTunnelTerminal(err)
		writeReason(writer, http.StatusBadGateway, ReasonBlindTunnelFailed, "")
		return true
	}
	defer actionLease.Release()

	// Offer the body-free attempt before Dial reaches egress admission or opens
	// a socket. A failed dial is still useful audit input, but losing this
	// optional record must not block the required blind connection.
	record, err := handler.beginBlindAudit(
		request.Context(),
		egressID,
		audit.ID(),
		"https://"+authority,
		resolved, audit.ObservationStamp(),
	)
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonBlindTunnelFailed, "")
		return true
	}
	egressOutcome := egressaudit.OutcomeFailed
	egressErrorClass := blindTunnelFailureClass
	result := blindtunnel.Result{}
	defer func() {
		handler.completeBlindAudit(
			record,
			egressOutcome,
			egressErrorClass,
			result,
		)
	}()

	upstream, lease, err := handler.blindTunnels.Dial(
		request.Context(),
		blindtunnel.DialRequest{
			RequestID: egressID,
			Action:    actionLease,
			Authority: authority,
			Host:      host,
			Port:      port,
			Egress:    resolved,
		},
	)
	if err != nil {
		egressOutcome, connectionTerminal.Outcome, egressErrorClass =
			blindTunnelTerminal(err)
		connectionTerminal.ErrorClass = egressErrorClass
		if errors.Is(err, egressnetwork.ErrPrivateTarget) {
			writeReason(writer, http.StatusForbidden, ReasonConnectionDenied, "private_destination_denied")
			return true
		}
		writeReason(writer, http.StatusBadGateway, ReasonBlindTunnelFailed, "")
		return true
	}
	defer lease.Release()
	defer upstream.Close()

	hijacker, ok := writer.(http.Hijacker)
	if !ok {
		writeReason(writer, http.StatusInternalServerError, ReasonBlindTunnelFailed, "")
		return true
	}
	client, buffered, err := hijacker.Hijack()
	if err != nil {
		egressOutcome, connectionTerminal.Outcome, egressErrorClass =
			blindTunnelTerminal(err)
		connectionTerminal.ErrorClass = egressErrorClass
		return true
	}
	client = &hijackedConnection{Conn: client, reader: buffered.Reader}
	if !handler.attachConnection(active, client) {
		egressOutcome, connectionTerminal.Outcome, egressErrorClass =
			blindTunnelTerminal(context.Canceled)
		connectionTerminal.ErrorClass = egressErrorClass
		_ = client.Close()
		return true
	}
	defer client.Close()
	if err := writeConnectEstablished(buffered); err != nil {
		egressOutcome, connectionTerminal.Outcome, egressErrorClass =
			blindTunnelTerminal(err)
		connectionTerminal.ErrorClass = egressErrorClass
		return true
	}

	result, err = blindtunnel.Copy(request.Context(), client, upstream)
	egressOutcome, connectionTerminal.Outcome, egressErrorClass =
		blindTunnelTerminal(err)
	connectionTerminal.ErrorClass = egressErrorClass
	connectionTerminal.BytesUp = uint64(result.BytesOut)
	connectionTerminal.BytesDown = uint64(result.BytesIn)
	return true
}

func blindTunnelTerminal(
	err error,
) (egressaudit.Outcome, connectionevent.Outcome, string) {
	switch {
	case err == nil:
		return egressaudit.OutcomeCompleted,
			connectionevent.OutcomeCompleted, ""
	case errors.Is(err, context.Canceled), errors.Is(err, net.ErrClosed):
		return egressaudit.OutcomeCanceled,
			connectionevent.OutcomeCanceled, "canceled"
	case errors.Is(err, context.DeadlineExceeded):
		return egressaudit.OutcomeFailed,
			connectionevent.OutcomeFailed, "deadline"
	case errors.Is(err, egressnetwork.ErrPrivateTarget):
		return egressaudit.OutcomeFailed,
			connectionevent.OutcomeFailed, "private_destination_denied"
	default:
		return egressaudit.OutcomeFailed,
			connectionevent.OutcomeFailed, blindTunnelFailureClass
	}
}

func (handler *Handler) resolveBlindEgress(ctx context.Context) (egressprofile.Resolved, error) {
	if handler.egressDefaults == nil {
		return egressprofile.Resolved{}, egressprofile.ErrDefaultUnavailable
	}
	resolved, err := handler.egressDefaults.Resolve(ctx, egressprofile.Inherit(), egressprofile.Inherit())
	if err != nil {
		return egressprofile.Resolved{}, err
	}
	if err = resolved.Validate(); err != nil {
		return egressprofile.Resolved{}, err
	}
	if resolved.Source() != egressprofile.SelectionGlobal && resolved.Source() != egressprofile.SelectionBuiltin {
		return egressprofile.Resolved{}, egressprofile.ErrDefaultUnavailable
	}
	return resolved, nil
}

func (handler *Handler) beginBlindAudit(
	ctx context.Context,
	egressID string,
	connectionID string,
	targetOrigin string,
	resolved egressprofile.Resolved,
	stamps ...recording.Stamp,
) (egressaudit.Attempt, error) {
	if err := resolved.Validate(); err != nil {
		return egressaudit.Attempt{}, err
	}
	if resolved.Source() != egressprofile.SelectionGlobal && resolved.Source() != egressprofile.SelectionBuiltin {
		return egressaudit.Attempt{}, errors.New("blind egress requires global or builtin selection")
	}
	if handler.egressAudit == nil {
		return egressaudit.Attempt{}, nil
	}
	decision := egressaudit.BuiltInDirectDecision(egressaudit.AuthorityNetwork)
	decision.SelectionSource, decision.DefaultRevision = resolved.Source(), resolved.DefaultRevision()
	if resolved.Source() == egressprofile.SelectionGlobal {
		decision.PolicyID, decision.PolicyRevision, decision.RuleID = "runtime.egress-default", resolved.DefaultRevision(), "global.default"
	}
	decision.ProxyID, decision.ProxyRevision = resolved.Profile().ID.String(), uint64(resolved.Profile().Revision)
	attempt, err := egressaudit.New(egressaudit.NewInput{
		ObservationStamp: firstObservationStamp(stamps),
		ID:               egressID,
		ConnectionID:     connectionID,
		Purpose:          egressaudit.PurposeBlindTunnel,
		PayloadClass:     egressaudit.PayloadOpaqueTunnel,
		Parent: egressaudit.ParentRef{
			Kind: egressaudit.ParentBlindConnection,
			ID:   connectionID,
		},
		Caller:       egressaudit.CallerCore,
		TargetOrigin: targetOrigin,
		Decision:     decision,
		StartedAt:    handler.clock(),
	})
	if err != nil {
		handler.reportTerminalFailure(err)
		return egressaudit.Attempt{}, nil
	}
	handler.egressAudit.ObserveEgress(attempt.ObservationStamp(), attempt)
	return attempt, nil
}

func (handler *Handler) completeBlindAudit(
	attempt egressaudit.Attempt,
	outcome egressaudit.Outcome,
	errorClass string,
	result blindtunnel.Result,
) {
	if handler.egressAudit == nil || attempt.ID() == "" {
		return
	}
	terminal, err := attempt.Finish(egressaudit.TerminalInput{
		Outcome:     outcome,
		ErrorClass:  errorClass,
		BytesOut:    result.BytesOut,
		BytesIn:     result.BytesIn,
		CompletedAt: attempt.ClampCompletion(handler.clock()),
	})
	if err != nil {
		handler.reportTerminalFailure(fmt.Errorf(
			"construct blind-tunnel EgressAttempt terminal: %w",
			err,
		))
		return
	}
	handler.egressAudit.ObserveEgress(terminal.ObservationStamp(), terminal)
}

func (handler *Handler) reportTerminalFailure(err error) {
	reporter, ok := handler.egressAudit.(terminalFailureReporter)
	if ok {
		reporter.ReportTerminalFailure(err)
	}
}

// serveCleartextForward forwards a cleartext proxy request to its own origin.
// A proxy sees the cleartext request line, but this path does not inspect or
// retain the body. DecryptionBlind means content was not inspected, not that
// the client request was encrypted.
func (handler *Handler) serveCleartextForward(
	writer http.ResponseWriter,
	request *http.Request,
	active *operation,
	audit *connectionevent.Connection,
	source connectionevent.Source,
	policyRuleID string,
) bool {
	if handler.blindTunnels == nil {
		if handler.denyConnection(
			request.Context(),
			audit,
			source,
			ReasonConnectOnly,
		) != nil {
			writeReason(
				writer,
				http.StatusServiceUnavailable,
				ReasonConnectionAuditUnavailable,
				"",
			)
			return false
		}
		writeReason(writer, http.StatusMethodNotAllowed, ReasonConnectOnly, "")
		return true
	}
	if request.URL.Scheme != "http" {
		writeReason(writer, http.StatusBadRequest, ReasonConnectAuthorityInvalid, "")
		return true
	}
	host, port, err := cleartextAuthority(request.URL.Host)
	if err != nil {
		writeReason(writer, http.StatusBadRequest, ReasonConnectAuthorityInvalid, "")
		return true
	}
	authority := net.JoinHostPort(host, strconv.Itoa(int(port)))
	if err := audit.Decide(
		request.Context(),
		connectionevent.DecisionEvidence{
			Source:     source,
			Decision:   connectionevent.DecisionAllow,
			RuleID:     policyRuleID,
			RouteHost:  host,
			Decryption: connectionevent.DecryptionBlind,
		},
	); err != nil {
		writeReason(
			writer,
			http.StatusServiceUnavailable,
			ReasonConnectionAuditUnavailable,
			"",
		)
		return false
	}
	connectionTerminal := connectionevent.TerminalEvidence{
		Outcome:    connectionevent.OutcomeFailed,
		ErrorClass: blindTunnelFailureClass,
	}
	defer func() { handler.finishConnectionAudit(audit, connectionTerminal) }()

	ctx, cancel := context.WithCancel(request.Context())
	defer cancel()
	request = request.WithContext(ctx)
	if !handler.attachCancellation(active, cancel) {
		_, connectionTerminal.Outcome, connectionTerminal.ErrorClass = blindTunnelTerminal(context.Canceled)
		return true
	}

	resolved, err := handler.resolveBlindEgress(request.Context())
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonBlindTunnelFailed, "")
		return true
	}
	egressID, err := handler.exchangeIDs.NewExchangeID(request.Context())
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonProxyStopping, "")
		return true
	}
	actionLease, err := handler.blindTunnels.BeginAction(
		request.Context(),
		offlinehold.ActionRequest{ActionID: egressID},
	)
	if err != nil {
		writeReason(writer, http.StatusBadGateway, ReasonBlindTunnelFailed, "")
		return true
	}
	defer actionLease.Release()
	record, err := handler.beginBlindAudit(
		request.Context(), egressID, audit.ID(), "http://"+authority,
		resolved, audit.ObservationStamp(),
	)
	if err != nil {
		writeReason(writer, http.StatusServiceUnavailable, ReasonBlindTunnelFailed, "")
		return true
	}
	egressOutcome := egressaudit.OutcomeFailed
	egressErrorClass := blindTunnelFailureClass
	var countedUpstream *countingConnection
	defer func() {
		result := blindtunnel.Result{}
		if countedUpstream != nil {
			result.BytesOut = int64(countedUpstream.bytesWritten.Load())
			result.BytesIn = int64(countedUpstream.bytesRead.Load())
		}
		handler.completeBlindAudit(record, egressOutcome, egressErrorClass, result)
		connectionTerminal.BytesUp = uint64(result.BytesOut)
		connectionTerminal.BytesDown = uint64(result.BytesIn)
	}()
	var lease offlinehold.Lease
	defer func() {
		if lease != nil {
			lease.Release()
		}
	}()
	// Closing the upstream cannot unblock a read of an incomplete downstream
	// upload, or a blocked downstream response write. Interrupt both directions
	// before closing the body, whose Close can itself wait for a read to finish.
	controller := http.NewResponseController(writer)
	joinRequest := joinCancellation(ctx, func() {
		_ = controller.SetReadDeadline(time.Now())
		_ = controller.SetWriteDeadline(time.Now())
		if request.Body != nil {
			_ = request.Body.Close()
		}
	})
	defer func() {
		// A server upload Close may drain unread bytes even after a dial
		// failure. Keep cancellation armed until that synchronous I/O returns.
		if request.Body != nil {
			_ = request.Body.Close()
		}
		joinRequest()
	}()
	upstream, lease, err := handler.blindTunnels.Dial(
		request.Context(),
		blindtunnel.DialRequest{
			RequestID: egressID,
			Action:    actionLease,
			Authority: authority,
			Host:      host,
			Port:      port,
			Egress:    resolved,
		},
	)
	if err != nil {
		egressOutcome, connectionTerminal.Outcome, egressErrorClass = blindTunnelTerminal(err)
		connectionTerminal.ErrorClass = egressErrorClass
		if errors.Is(err, egressnetwork.ErrPrivateTarget) {
			writeReason(writer, http.StatusForbidden, ReasonConnectionDenied, "private_destination_denied")
			return true
		}
		writeReason(writer, http.StatusBadGateway, ReasonBlindTunnelFailed, "")
		return true
	}
	joinUpstream := joinBodyCancellation(request.Context(), upstream)
	defer func() {
		_ = upstream.Close()
		joinUpstream()
	}()
	// Count transport bytes, including HTTP framing, without retaining the body.
	countedUpstream = &countingConnection{Conn: upstream}
	if !handler.attachConnection(active, countedUpstream) {
		egressOutcome, connectionTerminal.Outcome, egressErrorClass = blindTunnelTerminal(context.Canceled)
		connectionTerminal.ErrorClass = egressErrorClass
		return true
	}
	forwardFailure := func(err error, errorClass string) {
		if request.Context().Err() != nil {
			err = request.Context().Err()
		}
		egressOutcome, connectionTerminal.Outcome, egressErrorClass = blindTunnelTerminal(err)
		if egressErrorClass == blindTunnelFailureClass {
			egressErrorClass = errorClass
		}
		connectionTerminal.ErrorClass = egressErrorClass
	}

	// Write in origin form and without hop-by-hop or proxy headers, so the
	// origin sees an ordinary request and never a proxy credential.
	forwarded := request.Clone(request.Context())
	forwarded.RequestURI = ""
	forwarded.Header = forwardableHeaders(request.Header)
	forwarded.Host = request.URL.Host
	if err := forwarded.Write(countedUpstream); err != nil {
		forwardFailure(err, "forward_write_failed")
		writeReason(writer, http.StatusBadGateway, ReasonBlindTunnelFailed, "")
		return true
	}
	response, err := http.ReadResponse(bufio.NewReader(countedUpstream), forwarded)
	if err != nil {
		forwardFailure(err, "forward_read_failed")
		writeReason(writer, http.StatusBadGateway, ReasonBlindTunnelFailed, "")
		return true
	}
	defer response.Body.Close()
	copyResponseHeaders(writer.Header(), response.Header)
	writer.WriteHeader(response.StatusCode)
	if _, err := io.Copy(writer, response.Body); err != nil {
		forwardFailure(err, "forward_response_failed")
		return true
	}
	egressOutcome = egressaudit.OutcomeCompleted
	egressErrorClass = ""
	connectionTerminal.Outcome = connectionevent.OutcomeCompleted
	connectionTerminal.ErrorClass = ""
	return true
}

func cleartextAuthority(hostPort string) (string, uint16, error) {
	if host, port, err := splitAuthority(hostPort); err == nil {
		return host, port, nil
	}
	host := canonicalCONNECTHost(hostPort)
	if host == "" || strings.Contains(host, ":") {
		return "", 0, errors.New("cleartext authority is invalid")
	}
	return host, 80, nil
}

func cleartextProviderOrigin(value *url.URL) (originidentity.ProviderOrigin, error) {
	if value == nil || value.Scheme != "http" {
		return originidentity.ProviderOrigin{}, errors.New("cleartext origin is invalid")
	}
	host, port, err := cleartextAuthority(value.Host)
	if err != nil {
		return originidentity.ProviderOrigin{}, err
	}
	authority := host
	if strings.Contains(host, ":") {
		authority = "[" + host + "]"
	}
	if port != 80 {
		authority = net.JoinHostPort(host, strconv.Itoa(int(port)))
	}
	return originidentity.ParseProviderOrigin("http://" + authority)
}

// forwardableHeaders removes proxy and hop-by-hop headers so the origin sees
// an ordinary request and never this proxy's credential.
func forwardableHeaders(source http.Header) http.Header {
	headers := source.Clone()
	if headers == nil {
		headers = make(http.Header)
	}
	hopbyhop.RemoveConnectionNamed(headers)
	for _, name := range []string{
		"Connection",
		"Proxy-Authorization",
		"Proxy-Connection",
		"Keep-Alive",
		"Te",
		"Trailer",
		"Transfer-Encoding",
		"Upgrade",
	} {
		headers.Del(name)
	}
	return headers
}

// policyTarget is what the connection is asking to reach. A CONNECT names it
// in the authority; a cleartext forward names it in the absolute
// request-target.
func policyTarget(
	request *http.Request,
	cleartextForward bool,
) (string, uint16) {
	if cleartextForward {
		host, port, err := cleartextAuthority(request.URL.Host)
		if err != nil {
			return "", 0
		}
		return host, port
	}
	host, port, err := splitAuthority(request.Host)
	if err != nil {
		return "", 0
	}
	return host, port
}

func firstObservationStamp(stamps []recording.Stamp) recording.Stamp {
	if len(stamps) == 0 {
		return recording.Stamp{}
	}
	return stamps[0]
}
