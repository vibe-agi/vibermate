package capturecontrol

import (
	"bytes"
	"crypto/x509"
	"encoding/pem"
	"errors"
	"github.com/vibe-agi/vibermate/internal/capturescope"
	"path/filepath"
	"time"

	"github.com/vibe-agi/vibermate/internal/capturegrant"
	"github.com/vibe-agi/vibermate/internal/capturerun"
	"github.com/vibe-agi/vibermate/internal/clientadapter"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/originidentity"
)

const ClientAdapterSourcePrelaunchDigestCatalog = "prelaunch_digest_catalog"

type ProxyDelivery = capturegrant.ProxyDelivery

const (
	ProxyDeliveryLocalListener = capturegrant.ProxyDeliveryLocalListener
	ProxyDeliveryClientRelay   = capturegrant.ProxyDeliveryClientRelay
)

// CaptureRunView is the exact additionalProperties:false representation used
// by the contracted create, attach-process, and heartbeat responses. Lifecycle
// state and traffic observation belong to the Desktop audit projection, not
// this launcher-facing wire.
type CaptureRunView struct {
	ID                  string                        `json:"id"`
	ExecutableLabel     string                        `json:"executableLabel"`
	CWD                 string                        `json:"cwd"`
	ProcessID           int                           `json:"processId,omitempty"`
	CreatedAt           time.Time                     `json:"createdAt"`
	ExpiresAt           time.Time                     `json:"expiresAt"`
	ClientAdapterState  clientadapter.Status          `json:"clientAdapterState"`
	ClientRecognition   clientadapter.Recognition     `json:"clientRecognition"`
	CatalogRevision     clientadapter.CatalogRevision `json:"catalogRevision"`
	ClientAdapter       *ClientAdapterView            `json:"clientAdapter,omitempty"`
	ClientAdapterReason string                        `json:"clientAdapterReason,omitempty"`
}

// ClientAdapterView intentionally projects only fields admitted by the wire
// schema. In particular, releaseSha256 and features remain internal evidence.
type ClientAdapterView struct {
	ID              string                        `json:"id"`
	Revision        clientadapter.AdapterRevision `json:"revision"`
	Version         string                        `json:"version"`
	CatalogRevision clientadapter.CatalogRevision `json:"catalogRevision"`
	Source          string                        `json:"source"`
	InstallShape    clientadapter.InstallShape    `json:"installShape"`
	LaunchRecipe    clientadapter.LaunchRecipe    `json:"launchRecipe"`
}

// ClientLaunchAdapterView adds only the exact-version behavior the launcher
// must enforce. CaptureRun audit projections intentionally retain the smaller
// identity-only ClientAdapterView.
type ClientLaunchAdapterView struct {
	ClientAdapterView
	StreamingFallbackPolicy clientadapter.StreamingFallbackPolicy `json:"streamingFallbackPolicy"`
}

// ClientSignerView freezes the signer wire independently of the internal
// evidence type so future verifier fields cannot silently expand the grant.
// The launcher derives a recognized Claude Code's fallback instruction from
// ID, LaunchRecipe and InstallShape and the grant's managed authorities (ADR
// 0026); no field carries it.
type ClientSignerView struct {
	ID              string                        `json:"id"`
	Revision        clientadapter.AdapterRevision `json:"revision"`
	CatalogRevision clientadapter.CatalogRevision `json:"catalogRevision"`
	InstallShape    clientadapter.InstallShape    `json:"installShape"`
	LaunchRecipe    clientadapter.LaunchRecipe    `json:"launchRecipe"`
	SignedPath      string                        `json:"signedPath"`
}

// LaunchGrant is the one-time launcher response. Both capabilities are
// sensitive and memory-only; none of the nested evidence includes internal
// release digests or feature flags.
type LaunchGrant struct {
	LocalRecovery   *LocalRecoveryView            `json:"localRecovery,omitempty"`
	NativeToolLogin *NativeToolLoginView          `json:"nativeToolLogin,omitempty"`
	Run             CaptureRunView                `json:"run"`
	CatalogRevision clientadapter.CatalogRevision `json:"catalogRevision"`
	Recognition     clientadapter.Recognition     `json:"recognition"`
	Adapter         *ClientLaunchAdapterView      `json:"adapter,omitempty"`
	Signer          *ClientSignerView             `json:"signer,omitempty"`
	LaunchRecipe    clientadapter.LaunchRecipe    `json:"launchRecipe"`
	ExecutablePath  string                        `json:"executablePath"`
	ProxyAddress    string                        `json:"proxyAddress"`
	ProxyDelivery   capturegrant.ProxyDelivery    `json:"proxyDelivery"`
	ProxyToken      string                        `json:"proxyToken"`
	RunCapability   string                        `json:"runCapability"`
	RootPEMPath     string                        `json:"rootPemPath,omitempty"`
	RootPEM         string                        `json:"rootPem,omitempty"`
	// ProtectedAuthorities is the exact MITM/NO_PROXY boundary. A member does
	// not by itself authorize replacing the client's model-service credential.
	ProtectedAuthorities []string `json:"protectedAuthorities"`
	// ManagedCredentialAuthorities is the subset for which this launch may replace
	// ambient client authentication with a non-provider local placeholder.
	ManagedCredentialAuthorities []string `json:"managedCredentialAuthorities"`
	// LaunchEnvironment is the immutable Environment-revision overlay applied
	// only to the child process created for this Capture.
	LaunchEnvironment environment.LaunchEnvironmentPolicy `json:"launchEnvironment"`
	// CaptureScope is the launch revision's capture scope (ADR 0025). Absent
	// means the default: only built-in destinations stay off ViberMate.
	CaptureScope *capturescope.Policy `json:"captureScope,omitempty"`
}

type NativeToolLoginView = capturegrant.NativeToolLoginView

// LocalRecoveryView is non-secret launch evidence negotiated only by a local
// launcher. It identifies the original authority; it cannot revive a run.
type LocalRecoveryView struct {
	InitialEnvironmentID       environment.EnvironmentID `json:"initialEnvironmentId"`
	InitialEnvironmentRevision environment.Revision      `json:"initialEnvironmentRevision"`
	InitialEnvironmentDigest   string                    `json:"initialEnvironmentDigest"`
	LaunchAuthorityDigest      string                    `json:"launchAuthorityDigest"`
	CanNativeReview            bool                      `json:"canNativeReview"`
}

func (view LocalRecoveryView) validate(protected, managed []string) error {
	id, err := environment.NewEnvironmentID(view.InitialEnvironmentID.String())
	if err != nil {
		return err
	}
	digest, err := environment.ParseCandidateDigest(view.InitialEnvironmentDigest)
	if err != nil || digest.String() != view.InitialEnvironmentDigest {
		return errors.New("local recovery environment digest is invalid")
	}
	authority, err := environment.ParseCandidateDigest(view.LaunchAuthorityDigest)
	if err != nil || authority.String() != view.LaunchAuthorityDigest {
		return errors.New("local recovery authority digest is invalid")
	}
	_, err = environment.RestoreLaunchAuthorityBoundary(id, view.InitialEnvironmentRevision, digest, protected, managed, environment.LaunchAuthorityDigest(authority))
	return err
}

// CaptureRunViewOf projects a trusted lifecycle view onto the contracted
// launcher wire. A persisted run is either verified or generic; failed adapter
// detection is rejected before the lifecycle creates a run.
func CaptureRunViewOf(view capturerun.View) CaptureRunView {
	state := clientadapter.StatusGeneric
	if view.Adapter != nil {
		state = clientadapter.StatusVerified
	}
	return CaptureRunView{
		ID:                 view.ID,
		ExecutableLabel:    view.ExecutableLabel,
		CWD:                view.CWD,
		ProcessID:          view.ProcessID,
		CreatedAt:          view.CreatedAt,
		ExpiresAt:          view.ExpiresAt,
		ClientAdapterState: state,
		ClientRecognition:  capturerun.NormalizedRecognition(view.Recognition),
		CatalogRevision:    view.CatalogRevision,
		ClientAdapter:      clientAdapterViewOf(view.Adapter),
	}
}

func clientAdapterViewOf(
	evidence *clientadapter.Evidence,
) *ClientAdapterView {
	if evidence == nil {
		return nil
	}
	return &ClientAdapterView{
		ID:              evidence.ID,
		Revision:        evidence.Revision,
		Version:         evidence.Version,
		CatalogRevision: evidence.CatalogRevision,
		Source:          ClientAdapterSourcePrelaunchDigestCatalog,
		InstallShape:    evidence.InstallShape,
		LaunchRecipe:    evidence.LaunchRecipe,
	}
}

func clientLaunchAdapterViewOf(
	evidence *clientadapter.Evidence,
) *ClientLaunchAdapterView {
	identity := clientAdapterViewOf(evidence)
	if identity == nil {
		return nil
	}
	return &ClientLaunchAdapterView{
		ClientAdapterView: *identity,
		StreamingFallbackPolicy: clientadapter.
			StreamingFallbackPolicyOf(evidence),
	}
}

func clientSignerViewOf(
	evidence *clientadapter.SignerEvidence,
) *ClientSignerView {
	if evidence == nil {
		return nil
	}
	return &ClientSignerView{
		ID:              evidence.ID,
		Revision:        evidence.Revision,
		CatalogRevision: evidence.CatalogRevision,
		InstallShape:    evidence.InstallShape,
		LaunchRecipe:    evidence.LaunchRecipe,
		SignedPath:      evidence.SignedPath,
	}
}

func (view CaptureRunView) validate() error {
	if view.ID == "" || view.ExecutableLabel == "" || view.CWD == "" ||
		view.ProcessID < 0 || view.CreatedAt.IsZero() || view.ExpiresAt.IsZero() ||
		!view.ExpiresAt.After(view.CreatedAt) ||
		!view.CatalogRevision.Valid() || !view.ClientRecognition.Valid() {
		return errors.New("CaptureRun view is incomplete")
	}
	switch view.ClientAdapterState {
	case clientadapter.StatusVerified:
		if view.ClientAdapter == nil ||
			view.ClientRecognition != clientadapter.RecognitionVerified {
			return errors.New("CaptureRun verified adapter state is inconsistent")
		}
	case clientadapter.StatusGeneric:
		if view.ClientAdapter != nil ||
			view.ClientRecognition == clientadapter.RecognitionVerified {
			return errors.New("CaptureRun generic adapter state is inconsistent")
		}
	case clientadapter.StatusFailed:
		if view.ClientAdapter != nil {
			return errors.New("CaptureRun failed adapter state carries evidence")
		}
	default:
		return errors.New("CaptureRun adapter state is invalid")
	}
	if view.ClientAdapter != nil {
		if err := view.ClientAdapter.validate(); err != nil ||
			view.ClientAdapter.CatalogRevision != view.CatalogRevision {
			return errors.New("CaptureRun adapter evidence is inconsistent")
		}
	}
	return nil
}

func (evidence ClientAdapterView) validate() error {
	if evidence.ID == "" || evidence.Version == "" ||
		!evidence.Revision.Valid() || !evidence.CatalogRevision.Valid() ||
		evidence.Source != ClientAdapterSourcePrelaunchDigestCatalog ||
		!evidence.InstallShape.Valid() || !evidence.LaunchRecipe.Valid() ||
		evidence.LaunchRecipe == clientadapter.LaunchGeneric {
		return errors.New("client adapter wire evidence is invalid")
	}
	return nil
}

func (evidence ClientLaunchAdapterView) validate() error {
	if err := evidence.ClientAdapterView.validate(); err != nil ||
		!evidence.StreamingFallbackPolicy.Valid() {
		return errors.New("client launch adapter wire evidence is invalid")
	}
	if evidence.StreamingFallbackPolicy ==
		clientadapter.StreamingFallbackCoreOwned &&
		(evidence.ID != "claude-code" ||
			evidence.LaunchRecipe != clientadapter.LaunchNodeEnvProxy) {
		return errors.New("client adapter fallback policy is unsupported")
	}
	return nil
}

func (evidence ClientSignerView) validate() error {
	if evidence.ID == "" || !evidence.Revision.Valid() ||
		!evidence.CatalogRevision.Valid() || !evidence.InstallShape.Valid() ||
		!evidence.LaunchRecipe.Valid() ||
		evidence.LaunchRecipe == clientadapter.LaunchGeneric ||
		evidence.SignedPath == "" || !filepath.IsAbs(evidence.SignedPath) {
		return errors.New("client signer wire evidence is invalid")
	}
	return nil
}

// Validate is the one place a launch grant's producer and launcher consumer
// agree on evidence, recognition, recipe, and contracted run metadata.
func (grant LaunchGrant) Validate() error {
	if grant.LocalRecovery != nil {
		if grant.ProxyDelivery != capturegrant.ProxyDeliveryLocalListener || grant.LocalRecovery.validate(grant.ProtectedAuthorities, grant.ManagedCredentialAuthorities) != nil {
			return errors.New("CaptureRun local recovery evidence is invalid")
		}
	}
	if grant.NativeToolLogin != nil {
		if grant.NativeToolLogin.Validate() != nil {
			return errors.New("CaptureRun native login view is invalid")
		}
		origin, _ := originidentity.ParseProviderOrigin(grant.NativeToolLogin.Origin)
		found := false
		for _, authority := range grant.ProtectedAuthorities {
			if authority == origin.EndpointAuthority() {
				found = true
			}
		}
		if !found {
			return errors.New("CaptureRun native login origin is outside protected authority")
		}
	}
	if err := grant.Run.validate(); err != nil ||
		!grant.CatalogRevision.Valid() || !grant.LaunchRecipe.Valid() ||
		!grant.Recognition.Valid() || grant.ExecutablePath == "" ||
		!grant.ProxyDelivery.Valid() || grant.ProxyToken == "" ||
		grant.RunCapability == "" ||
		grant.ProxyToken == grant.RunCapability ||
		grant.ProtectedAuthorities == nil ||
		grant.ManagedCredentialAuthorities == nil ||
		grant.LaunchEnvironment.Validate() != nil ||
		(grant.CaptureScope != nil && grant.CaptureScope.Validate() != nil) ||
		grant.Run.CatalogRevision != grant.CatalogRevision ||
		grant.Run.ClientRecognition != grant.Recognition {
		return errors.New("CaptureRun launch grant is incomplete")
	}
	switch grant.ProxyDelivery {
	case capturegrant.ProxyDeliveryLocalListener:
		if grant.ProxyAddress == "" {
			return errors.New("local CaptureRun launch grant is missing its proxy")
		}
	case capturegrant.ProxyDeliveryClientRelay:
		// Empty is the Server wire state. The remote launcher replaces it with
		// its freshly-bound literal-loopback relay before building child env.
	default:
		return errors.New("CaptureRun proxy delivery is invalid")
	}
	if grant.Adapter != nil && grant.Signer != nil {
		return errors.New(
			"CaptureRun launch grant carries release and signer evidence at once",
		)
	}
	switch {
	case grant.Adapter != nil:
		if err := grant.Adapter.validate(); err != nil ||
			grant.Adapter.CatalogRevision != grant.CatalogRevision ||
			grant.Adapter.LaunchRecipe != grant.LaunchRecipe ||
			grant.LaunchRecipe == clientadapter.LaunchGeneric ||
			grant.Recognition != clientadapter.RecognitionVerified ||
			grant.Run.ClientAdapter == nil ||
			*grant.Run.ClientAdapter != grant.Adapter.ClientAdapterView {
			return errors.New(
				"CaptureRun launch grant adapter evidence is inconsistent",
			)
		}
	case grant.Signer != nil:
		if err := grant.Signer.validate(); err != nil ||
			grant.Signer.CatalogRevision != grant.CatalogRevision ||
			grant.Signer.LaunchRecipe != grant.LaunchRecipe ||
			grant.LaunchRecipe == clientadapter.LaunchGeneric ||
			grant.Recognition != clientadapter.RecognitionRecognized ||
			grant.Run.ClientAdapter != nil {
			return errors.New(
				"CaptureRun launch grant signer evidence is inconsistent",
			)
		}
	default:
		if grant.LaunchRecipe != clientadapter.LaunchGeneric ||
			(grant.Run.ClientAdapter != nil &&
				len(grant.ProtectedAuthorities) != 0) {
			return errors.New(
				"CaptureRun launch grant omitted the evidence its recipe rests on",
			)
		}
	}
	if grant.LaunchRecipe.RequiresRoot() {
		if (grant.RootPEMPath == "") == (grant.RootPEM == "") {
			return errors.New("CaptureRun launch grant must carry exactly one Root delivery")
		}
		if grant.RootPEM != "" && !validRootPEM(grant.RootPEM) {
			return errors.New("CaptureRun launch grant carries an invalid inline Root")
		}
	} else if grant.RootPEMPath != "" || grant.RootPEM != "" {
		return errors.New("generic CaptureRun launch grant carries a Root")
	}
	protected := make(map[string]struct{}, len(grant.ProtectedAuthorities))
	for _, authority := range grant.ProtectedAuthorities {
		if authority == "" {
			return errors.New("CaptureRun protected authority is empty")
		}
		protected[authority] = struct{}{}
	}
	managed := make(
		map[string]struct{},
		len(grant.ManagedCredentialAuthorities),
	)
	for _, authority := range grant.ManagedCredentialAuthorities {
		if _, allowed := protected[authority]; !allowed {
			return errors.New(
				"CaptureRun managed authority is outside the protected set",
			)
		}
		if _, duplicate := managed[authority]; duplicate {
			return errors.New("CaptureRun managed authority is duplicated")
		}
		managed[authority] = struct{}{}
	}
	return nil
}

func validRootPEM(value string) bool {
	if value == "" || len(value) > 64<<10 {
		return false
	}
	block, rest := pem.Decode([]byte(value))
	if block == nil || block.Type != "CERTIFICATE" ||
		len(bytes.TrimSpace(rest)) != 0 {
		return false
	}
	certificate, err := x509.ParseCertificate(block.Bytes)
	return err == nil && certificate.IsCA
}
