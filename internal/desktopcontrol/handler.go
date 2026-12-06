// Package desktopcontrol exposes the bounded Desktop control slice. It
// returns stable reason and i18n keys; localized user copy remains in catalogs.
package desktopcontrol

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"io"
	"log"
	"mime"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/vibe-agi/vibermate/internal/acpobservation"
	"github.com/vibe-agi/vibermate/internal/activity"
	"github.com/vibe-agi/vibermate/internal/agentconversation"
	"github.com/vibe-agi/vibermate/internal/captureassignment"
	"github.com/vibe-agi/vibermate/internal/captureidentity"
	"github.com/vibe-agi/vibermate/internal/capturerun"
	"github.com/vibe-agi/vibermate/internal/codelibrary"
	"github.com/vibe-agi/vibermate/internal/codexoauth"
	"github.com/vibe-agi/vibermate/internal/connectionevent"
	"github.com/vibe-agi/vibermate/internal/conversationprojection"
	"github.com/vibe-agi/vibermate/internal/desktoptrust"
	"github.com/vibe-agi/vibermate/internal/egressaudit"
	"github.com/vibe-agi/vibermate/internal/egressprofile"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/evidencearchive"
	"github.com/vibe-agi/vibermate/internal/exchange"
	"github.com/vibe-agi/vibermate/internal/exchangecontent"
	"github.com/vibe-agi/vibermate/internal/launchsnapshot"
	"github.com/vibe-agi/vibermate/internal/manualcapture"
	"github.com/vibe-agi/vibermate/internal/modelcatalog"
	"github.com/vibe-agi/vibermate/internal/nativetool"
	"github.com/vibe-agi/vibermate/internal/offlinehold"
	"github.com/vibe-agi/vibermate/internal/productbuild"
	"github.com/vibe-agi/vibermate/internal/productruntime"
	"github.com/vibe-agi/vibermate/internal/protocolspec"
	"github.com/vibe-agi/vibermate/internal/provideraccount"
	"github.com/vibe-agi/vibermate/internal/rawevidence"
	"github.com/vibe-agi/vibermate/internal/recording"
	"github.com/vibe-agi/vibermate/internal/resourcedeletion"
	"github.com/vibe-agi/vibermate/internal/serverconnection"
	"github.com/vibe-agi/vibermate/internal/toolapproval"
	"github.com/vibe-agi/vibermate/internal/upstreamendpoint"
	"github.com/vibe-agi/vibermate/internal/vlessprofile"
)

const (
	maxControlBodyBytes = 1 << 20
	minIdempotencyBytes = 16
	maxIdempotencyBytes = 128
)

type ReasonCode string

const (
	ReasonUnauthorized                       ReasonCode = "control_unauthorized"
	ReasonRouteNotFound                      ReasonCode = "control_route_not_found"
	ReasonInvalidRequest                     ReasonCode = "invalid_control_request"
	ReasonRevisionConflict                   ReasonCode = "revision_conflict"
	ReasonInspectionChanged                  ReasonCode = "inspection_changed"
	ReasonInspectionUnavailable              ReasonCode = "inspection_unavailable"
	ReasonEnvironmentNotFound                ReasonCode = "environment_not_found"
	ReasonEnvironmentDraftNotFound           ReasonCode = "environment_draft_not_found"
	ReasonClientToolAccessUnsupported        ReasonCode = "environment_client_tool_access_unsupported"
	ReasonProjectionUnavailable              ReasonCode = "environment_projection_unavailable"
	ReasonRuntimeUnavailable                 ReasonCode = "runtime_unavailable"
	ReasonApprovalNotFound                   ReasonCode = "approval_not_found"
	ReasonProbeFailed                        ReasonCode = "offline_probe_failed"
	ReasonConnectionNotFound                 ReasonCode = "connection_not_found"
	ReasonExchangeNotFound                   ReasonCode = "exchange_not_found"
	ReasonEnvironmentSystemOwned             ReasonCode = "environment_system_owned"
	ReasonEnvironmentPreviewStale            ReasonCode = "environment_preview_stale"
	ReasonEnvironmentUpstreamStale           ReasonCode = "environment_upstream_stale"
	ReasonEnvironmentChatGPTPlanNativeOnly   ReasonCode = "environment_chatgpt_plan_native_only"
	ReasonEnvironmentTranslationUnavailable  ReasonCode = "environment_translation_unavailable"
	ReasonDryRunFlowNotMatched               ReasonCode = "dry_run_flow_not_matched"
	ReasonDryRunInputInvalid                 ReasonCode = "dry_run_input_invalid"
	ReasonDryRunSelectorFailed               ReasonCode = "dry_run_selector_failed"
	ReasonDryRunTransformFailed              ReasonCode = "dry_run_transform_failed"
	ReasonDryRunEnvironmentDisabled          ReasonCode = "dry_run_environment_disabled"
	ReasonCaptureNotFound                    ReasonCode = "capture_not_found"
	ReasonCaptureAssignmentNotFound          ReasonCode = "capture_assignment_not_found"
	ReasonCaptureUnavailable                 ReasonCode = "capture_unavailable"
	ReasonEnvironmentUnavailable             ReasonCode = "environment_unavailable"
	ReasonUpstreamEndpointNotFound           ReasonCode = "upstream_endpoint_not_found"
	ReasonUpstreamEndpointConflict           ReasonCode = "upstream_endpoint_conflict"
	ReasonUpstreamEndpointUnavailable        ReasonCode = "upstream_endpoint_unavailable"
	ReasonProviderAccountNotFound            ReasonCode = "provider_account_not_found"
	ReasonProviderAccountConflict            ReasonCode = "provider_account_conflict"
	ReasonProviderAccountInUse               ReasonCode = "provider_account_in_use"
	ReasonProviderAccountUnavailable         ReasonCode = "provider_account_unavailable"
	ReasonCredentialRefreshFailed            ReasonCode = "credential_refresh_failed"
	ReasonCredentialReconnectRequired        ReasonCode = "credential_reconnect_required"
	ReasonCodexLoginNotFound                 ReasonCode = "codex_login_not_found"
	ReasonCodexLoginBusy                     ReasonCode = "codex_login_busy"
	ReasonCodexLoginCapacity                 ReasonCode = "codex_login_capacity"
	ReasonRawEvidenceNotFound                ReasonCode = "raw_evidence_not_found"
	ReasonRawEvidenceUnavailable             ReasonCode = "raw_evidence_unavailable"
	ReasonModelCatalogUnavailable            ReasonCode = "model_catalog_unavailable"
	ReasonModelCatalogTimeout                ReasonCode = "model_catalog_timeout"
	ReasonModelCatalogAuthenticationRejected ReasonCode = "model_catalog_authentication_rejected"
	ReasonMessageTransformTestFailed         ReasonCode = "message_transform_test_failed"
	ReasonAccountSelectorTestFailed          ReasonCode = "account_selector_test_failed"
	ReasonCodeLibraryNotFound                ReasonCode = "code_library_not_found"
	ReasonCodeLibraryConflict                ReasonCode = "code_library_conflict"
	ReasonCodeLibraryUnavailable             ReasonCode = "code_library_unavailable"
	ReasonEgressProfileNotFound              ReasonCode = "egress_profile_not_found"
	ReasonEgressProfileConflict              ReasonCode = "egress_profile_conflict"
	ReasonEgressProfileUnavailable           ReasonCode = "egress_profile_unavailable"
	ReasonRootTrustUnavailable               ReasonCode = "root_trust_unavailable"
	ReasonRootTrustUnsupported               ReasonCode = "root_trust_unsupported"
	ReasonRootTrustPermissionDenied          ReasonCode = "root_trust_permission_denied"
	ReasonRootTrustUserCancelled             ReasonCode = "root_trust_user_cancelled"
	ReasonRootTrustConflict                  ReasonCode = "root_trust_conflict"
	ReasonRootResetActiveCaptures            ReasonCode = "root_reset_active_captures"
	ReasonRootResetRequiresRemoval           ReasonCode = "root_reset_requires_removal"
)

type StatusReader interface {
	Status() productruntime.RuntimeStatus
}

type ReadinessReader interface {
	Ready() bool
}

type StorageLocationReader interface {
	StorageLocation(context.Context) (productruntime.StorageLocation, error)
	CleanupExpiredStorage(context.Context) (resourcedeletion.Released, error)
	EvidenceArchivePreview(context.Context) (resourcedeletion.Released, error)
}

// SystemClock is available to standalone control-contract tests and tools.
// Product composition passes its single runtime Clock instead.
type SystemClock struct{}

func (SystemClock) Now() time.Time {
	return time.Now()
}

type OfflineActions interface {
	OfflineHoldSnapshot() offlinehold.Snapshot
	EnterOfflineHold(context.Context, uint64) (offlinehold.Snapshot, error)
	ResumeOfflineHold(context.Context, uint64) (offlinehold.Snapshot, error)
}

// ConversationIndexer adds exact client-owned session and actor evidence to
// the rebuildable Conversation index. A resolver failure must not make the
// underlying Activity journal unreadable, so callers treat Reindex as an
// additive refresh and Identity as the durable read boundary.
type ConversationIndexer interface {
	Reindex(context.Context, activity.ConversationIndexRequest) error
	Identity(context.Context, string) (agentconversation.ClientIdentity, error)
}

type ConversationIdentityInspector interface {
	InspectIdentity(context.Context, string) (conversationprojection.IdentityInspection, error)
}

type Options struct {
	ConversationIdentityInspection ConversationIdentityInspector
	ActivityInspection             activity.InspectionReader
	ActivityRecorder               activity.Recorder
	CaptureObservations            recording.CaptureObservationReader
	NetworkAccess                  *NetworkAccess
	ProductUpdates                 ProductUpdateReader
	NativeContentKey               [32]byte
	NativeTools                    nativetool.Repository
	NativeInspection               nativetool.InspectionReader
	NativeAuthority                nativetool.AuthorityRepository
	NativePreviews                 PendingPreviewReader
	ContentLimits                  *exchangecontent.SourceLimits
	LaunchSnapshots                *launchsnapshot.Store
	Storage                        StorageLocationReader
	ACP                            *acpobservation.Manager
	ACPInspection                  acpobservation.InspectionReader
	ACPMarkers                     acpobservation.MarkerReader
	Readiness                      ReadinessReader
	Status                         StatusReader
	Environments                   environment.Controller
	ClientToolAccess               ClientToolAccessBuilder
	DryRun                         func(context.Context, exchange.ClientRequest) (exchange.DryRunResult, error)
	Assignments                    captureassignment.Controller
	Activities                     activity.Runtime
	ConversationIndexer            ConversationIndexer
	Contents                       exchangecontent.Reader
	Connections                    connectionevent.Reader
	Egress                         egressaudit.Reader
	Approvals                      toolapproval.Controller
	Endpoints                      upstreamendpoint.Controller
	Accounts                       provideraccount.Controller
	AccountReads                   OwnedAccountReader
	CodexOAuth                     codexoauth.Inspector
	CodexLogins                    codexoauth.LoginController
	CodeLibrary                    codelibrary.Controller
	EgressProfiles                 egressprofile.Controller
	VLESSProfiles                  vlessprofile.Importer
	EgressDefaults                 egressprofile.Defaults
	EgressTester                   EgressTester
	Models                         modelcatalog.Reader
	ClientModels                   modelcatalog.ProviderMetadataReader
	RawEvidence                    rawevidence.Reader
	Offline                        OfflineActions
	// ProtocolPaths is the runtime's protocol-path table, passed in when the
	// runtime is built. Without it GET /api/v1/protocol-paths answers 404,
	// as a runtime older than the list does.
	ProtocolPaths []productruntime.ProtocolPath
	// ConnectionRules is the outbound firewall a person edits. A runtime
	// built without one keeps evaluating the rules it started with.
	ConnectionRules ConnectionRuleController
	// CaptureRuns is the read side of what is captured. It is not a control
	// path: it carries no capability in either direction.
	CaptureRuns    capturerun.Reader
	ManualCaptures manualcapture.Controller
	Archive        resourcedeletion.Archive
	ArchiveBarrier evidencearchive.ClearBarrier
	RootTrust      desktoptrust.Controller
	Clock          Clock
}

type NetworkAccess struct {
	SOCKSAddress   string `json:"socksAddress,omitempty"`
	VLESSAvailable bool   `json:"vlessAvailable"`
}

type Handler struct {
	captureObservations            recording.CaptureObservationReader
	networkAccess                  *NetworkAccess
	productUpdates                 ProductUpdateReader
	nativeContentKey               [32]byte
	nativeInspection               nativetool.InspectionReader
	nativeTools                    nativetool.Repository
	nativeAuthority                nativetool.AuthorityRepository
	nativePreviews                 PendingPreviewReader
	contentLimits                  *exchangecontent.SourceLimits
	launchSnapshots                *launchsnapshot.Store
	storage                        StorageLocationReader
	acp                            acpobservation.MarkerReader
	readiness                      ReadinessReader
	status                         StatusReader
	environments                   environment.Controller
	clientToolAccess               ClientToolAccessBuilder
	dryRun                         func(context.Context, exchange.ClientRequest) (exchange.DryRunResult, error)
	assignments                    captureassignment.Controller
	activities                     activity.Reader
	activityRecorder               activity.Recorder
	activityInspection             bool
	conversationIndexer            ConversationIndexer
	conversationIdentityInspection ConversationIdentityInspector
	contents                       exchangecontent.Reader
	connections                    connectionevent.Reader
	egress                         egressaudit.Reader
	approvals                      toolapproval.Controller
	endpoints                      upstreamendpoint.Controller
	accounts                       provideraccount.Controller
	accountReads                   OwnedAccountReader
	codexOAuth                     codexoauth.Inspector
	codexLogins                    codexoauth.LoginController
	codeLibrary                    codelibrary.Controller
	egressProfiles                 egressprofile.Controller
	vlessProfiles                  vlessprofile.Importer
	egressDefaults                 egressprofile.Defaults
	egressTester                   EgressTester
	models                         modelcatalog.Reader
	clientModels                   modelcatalog.ProviderMetadataReader
	protocolPaths                  *ProtocolPathPage
	rawEvidence                    rawevidence.Reader
	offline                        OfflineActions

	connectionRules ConnectionRuleController
	archive         resourcedeletion.Archive
	archiveBarrier  evidencearchive.ClearBarrier
	rootTrust       desktoptrust.Controller
	captureRuns     capturerun.Reader
	manualCaptures  manualcapture.Controller
	clock           Clock

	idempotent *idempotencyCache
	mux        *http.ServeMux
	indexMu    sync.Mutex
	indexing   bool
	indexScope string
	indexStart time.Time
	// After a successful enrichment, an unchanged Capture activity watermark
	// must not re-arm the 10k repair budget on directory polls.
	indexIdleScope     string
	indexIdleWatermark string
}

type StatusResponse struct {
	NetworkAccess *NetworkAccess               `json:"networkAccess,omitempty"`
	Generation    string                       `json:"generation"`
	Ready         bool                         `json:"ready"`
	APIVersion    string                       `json:"apiVersion"`
	ProductBuild  string                       `json:"productBuild"`
	StatusKey     string                       `json:"statusKey"`
	Runtime       productruntime.RuntimeStatus `json:"runtime"`
}

type ApprovalDecisionInput struct {
	Decision   toolapproval.Decision `json:"decision"`
	Scope      string                `json:"scope"`
	ReasonCode string                `json:"reasonCode,omitempty"`
}

func New(options Options) (*Handler, error) {
	var networkAccess *NetworkAccess
	if options.NetworkAccess != nil {
		value := *options.NetworkAccess
		if value.SOCKSAddress != "" {
			address, err := serverconnection.ParseAddress(value.SOCKSAddress)
			if err != nil || address.String() != value.SOCKSAddress {
				return nil, errors.New("Host SOCKS access address is not canonical")
			}
		}
		networkAccess = &value
	}
	if options.NativeContentKey == ([32]byte{}) {
		if _, err := rand.Read(options.NativeContentKey[:]); err != nil {
			return nil, err
		}
	}
	if options.ContentLimits == nil {
		limits, err := exchangecontent.DefaultSourceLimits()
		if err != nil {
			return nil, err
		}
		options.ContentLimits = &limits
	}
	if options.ContentLimits != nil {
		copy := *options.ContentLimits
		if err := copy.Validate(); err != nil {
			return nil, err
		}
		if _, err := detailOutputLimit(copy); err != nil {
			return nil, err
		}
		options.ContentLimits = &copy
	}
	if options.Readiness == nil ||
		options.Status == nil ||
		options.Environments == nil ||
		options.Assignments == nil ||
		(options.Activities == nil && options.ActivityInspection == nil) ||
		options.Contents == nil ||
		options.Connections == nil ||
		options.Egress == nil ||
		options.Approvals == nil ||
		options.Endpoints == nil ||
		options.Accounts == nil ||
		options.Offline == nil ||
		options.Clock == nil {
		return nil, errors.New("Desktop control dependencies are incomplete")
	}
	var activities activity.Reader = options.Activities
	recorder := options.ActivityRecorder
	if options.ActivityInspection != nil {
		activities = options.ActivityInspection
		if _, ok := options.Contents.(exchangecontent.InspectionReader); !ok {
			return nil, errors.New("Activity inspection requires independent content reader")
		}
	} else if recorder == nil {
		recorder = options.Activities
	}
	markers := options.ACPMarkers
	if markers == nil && options.ACP != nil {
		markers = options.ACP
	}
	var protocolPaths *ProtocolPathPage
	if options.ProtocolPaths != nil {
		page, err := protocolPathPageOf(options.ProtocolPaths)
		if err != nil {
			return nil, err
		}
		protocolPaths = page
	}
	handler := &Handler{
		networkAccess:                  networkAccess,
		productUpdates:                 options.ProductUpdates,
		nativeContentKey:               options.NativeContentKey,
		contentLimits:                  options.ContentLimits,
		launchSnapshots:                options.LaunchSnapshots,
		storage:                        options.Storage,
		acp:                            markers,
		readiness:                      options.Readiness,
		status:                         options.Status,
		environments:                   options.Environments,
		dryRun:                         options.DryRun,
		assignments:                    options.Assignments,
		clientToolAccess:               options.ClientToolAccess,
		activities:                     activities,
		activityRecorder:               recorder,
		activityInspection:             options.ActivityInspection != nil,
		captureObservations:            options.CaptureObservations,
		conversationIndexer:            options.ConversationIndexer,
		conversationIdentityInspection: options.ConversationIdentityInspection,
		contents:                       options.Contents,
		connections:                    options.Connections,
		egress:                         options.Egress,
		approvals:                      options.Approvals,
		nativeTools:                    options.NativeTools,
		nativeInspection:               options.NativeInspection,
		nativeAuthority:                nativeAuthorityDependency(options),
		nativePreviews:                 options.NativePreviews,
		endpoints:                      options.Endpoints,
		accounts:                       options.Accounts,
		accountReads:                   options.AccountReads,
		codexOAuth:                     options.CodexOAuth,
		codexLogins:                    options.CodexLogins,
		codeLibrary:                    options.CodeLibrary,
		egressProfiles:                 options.EgressProfiles,
		vlessProfiles:                  options.VLESSProfiles,
		egressDefaults:                 options.EgressDefaults,
		egressTester:                   options.EgressTester,
		models:                         options.Models,
		clientModels:                   options.ClientModels,
		protocolPaths:                  protocolPaths,
		rawEvidence:                    options.RawEvidence,
		offline:                        options.Offline,
		connectionRules:                options.ConnectionRules,
		archive:                        options.Archive,
		archiveBarrier:                 options.ArchiveBarrier,
		rootTrust:                      options.RootTrust,
		captureRuns:                    options.CaptureRuns,
		manualCaptures:                 options.ManualCaptures,
		clock:                          options.Clock,
		idempotent:                     newIdempotencyCache(),
		mux:                            http.NewServeMux(),
	}
	handler.mux.HandleFunc("GET /api/v1/status", handler.getStatus)
	handler.mux.HandleFunc("POST /api/v1/product-update/check", handler.checkProductUpdate)
	handler.mux.HandleFunc("GET /api/v1/storage", handler.getStorageLocation)
	handler.mux.HandleFunc(
		"POST /api/v1/storage/actions/cleanup-expired",
		handler.cleanupExpiredStorage,
	)
	handler.mux.HandleFunc("GET /api/v1/launch-environment/snapshots", handler.listLaunchSnapshots)
	handler.mux.HandleFunc("/api/v1/storage", handler.invalidRoute)
	handler.mux.HandleFunc("POST "+CodexLoginPath, handler.startCodexLogin)
	handler.mux.HandleFunc("GET "+CodexLoginPath+"/{loginId}", handler.getCodexLogin)
	handler.mux.HandleFunc("POST "+CodexLoginPath+"/{loginId}/callback", handler.completeCodexLogin)
	handler.mux.HandleFunc("DELETE "+CodexLoginPath+"/{loginId}", handler.cancelCodexLogin)
	if handler.rootTrust != nil {
		handler.mux.HandleFunc("GET /api/v1/platform/root-ca", handler.getRootCA)
		handler.mux.HandleFunc(
			"GET /api/v1/platform/root-ca/material",
			handler.getRootCAMaterial,
		)
		handler.mux.HandleFunc(
			"POST /api/v1/platform/root-ca/actions/replace",
			handler.replaceRootCA,
		)
	}
	handler.mux.HandleFunc("GET /api/v1/offline-hold", handler.getOfflineHold)
	handler.mux.HandleFunc(
		"POST /api/v1/offline-hold/actions/enter",
		handler.enterOfflineHold,
	)
	handler.mux.HandleFunc(
		"POST /api/v1/offline-hold/actions/resume",
		handler.resumeOfflineHold,
	)
	handler.mux.HandleFunc("GET /api/v1/environments", handler.listEnvironments)
	if options.ACPInspection != nil {
		handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}/acp", func(w http.ResponseWriter, r *http.Request) { handler.readACPInspection(w, r, options.ACPInspection) })
	} else if options.ACP != nil {
		handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}/acp", func(writer http.ResponseWriter, request *http.Request) {
			reference, err := captureidentity.ParseKey(request.PathValue("captureKey"))
			if err != nil || reference.Kind != captureidentity.KindManagedRun {
				writeProblem(writer, http.StatusNotFound, ReasonCaptureNotFound)
				return
			}
			record, err := options.ACP.Read(request.Context(), reference.ID)
			if errors.Is(err, acpobservation.ErrNotFound) {
				writeProblem(writer, http.StatusNotFound, "acp_observation_not_found")
				return
			}
			if err != nil {
				writeProblem(writer, http.StatusServiceUnavailable, "acp_observation_unavailable")
				return
			}
			writeJSON(writer, http.StatusOK, record)
		})
	}
	handler.mux.HandleFunc(
		"POST /api/v1/message-transforms/actions/test",
		handler.testMessageTransform,
	)
	handler.mux.HandleFunc(
		"POST /api/v1/account-selectors/actions/test",
		handler.testAccountSelector,
	)
	if handler.codeLibrary != nil {
		handler.mux.HandleFunc("GET /api/v1/code-library", handler.listCodeLibrary)
		handler.mux.HandleFunc("POST /api/v1/code-library/collections", handler.createCodeLibraryCollection)
		handler.mux.HandleFunc("PUT /api/v1/code-library/transforms/{transformId}", handler.publishCodeLibraryTransform)
		handler.mux.HandleFunc("DELETE /api/v1/code-library/transforms/{transformId}", handler.deleteCodeLibraryTransform)
		handler.mux.HandleFunc(
			"GET /api/v1/code-library/transforms/{transformId}/revisions/{transformRevision}",
			handler.getCodeLibraryTransformRevision,
		)
		handler.mux.HandleFunc(
			"PUT /api/v1/code-library/account-selectors/{selectorId}",
			handler.publishCodeLibraryAccountSelector,
		)
		handler.mux.HandleFunc(
			"DELETE /api/v1/code-library/account-selectors/{selectorId}",
			handler.deleteCodeLibraryAccountSelector,
		)
		handler.mux.HandleFunc(
			"GET /api/v1/code-library/account-selectors/{selectorId}/revisions/{selectorRevision}",
			handler.getCodeLibraryAccountSelectorRevision,
		)
	}
	handler.mux.HandleFunc("GET /api/v1/egress-default", handler.getEgressDefault)
	handler.mux.HandleFunc("PUT /api/v1/egress-default", handler.setEgressDefault)
	if handler.egressProfiles != nil {
		handler.mux.HandleFunc("GET /api/v1/egress-profiles", handler.listEgressProfiles)
		handler.mux.HandleFunc("PUT /api/v1/egress-profiles/{egressId}", handler.publishEgressProfile)
		handler.mux.HandleFunc("DELETE /api/v1/egress-profiles/{egressId}", handler.deleteEgressProfile)
		handler.mux.HandleFunc(
			"GET /api/v1/egress-profiles/{egressId}/revisions/{egressRevision}",
			handler.getEgressProfileRevision,
		)
	}
	if handler.egressTester != nil {
		handler.mux.HandleFunc("POST /api/v1/egress-profiles/actions/test", handler.testEgressProfile)
	}
	if handler.vlessProfiles != nil {
		handler.mux.HandleFunc("POST /api/v1/egress-profiles/import-vless", handler.importVLESSProfile)
		handler.mux.HandleFunc("GET /api/v1/egress-profiles/{egressId}/revisions/{egressRevision}/vless-settings", handler.getVLESSSettings)
	}
	handler.mux.HandleFunc("GET /api/v1/upstream-endpoints", handler.listUpstreamEndpoints)
	handler.mux.HandleFunc("POST /api/v1/upstream-endpoints", handler.createUpstreamEndpoint)
	handler.mux.HandleFunc("GET /api/v1/upstream-endpoints/{endpointId}", handler.getUpstreamEndpoint)
	if handler.models != nil {
		handler.mux.HandleFunc(
			"GET /api/v1/upstream-endpoints/{endpointId}/models",
			handler.getUpstreamEndpointModels,
		)
	}
	if handler.clientModels != nil {
		handler.mux.HandleFunc("GET /api/v1/client-models", handler.getClientModels)
	}
	if handler.protocolPaths != nil {
		handler.mux.HandleFunc("GET "+ProtocolPathsPath, handler.listProtocolPaths)
	}
	handler.mux.HandleFunc("GET /api/v1/provider-accounts", handler.listProviderAccounts)
	handler.mux.HandleFunc("POST /api/v1/provider-accounts", handler.createProviderAccount)
	handler.mux.HandleFunc("GET /api/v1/provider-accounts/{accountId}", handler.getProviderAccount)
	handler.mux.HandleFunc("PUT /api/v1/provider-accounts/{accountId}/note", handler.setProviderAccountNote)
	handler.mux.HandleFunc("PUT /api/v1/provider-accounts/{accountId}/settings", handler.setProviderAccountSettings)
	handler.mux.HandleFunc("GET /api/v1/provider-accounts/{accountId}/account-facts", handler.getAccountFacts)
	handler.mux.HandleFunc("POST /api/v1/provider-accounts/{accountId}/actions/redeem-reset-credit", handler.redeemResetCredit)
	handler.mux.HandleFunc("DELETE /api/v1/provider-accounts/{accountId}", handler.deleteProviderAccount)
	handler.mux.HandleFunc("DELETE /api/v1/environments/{environmentId}", handler.deleteEnvironment)
	handler.mux.HandleFunc("DELETE /api/v1/upstream-endpoints/{endpointId}", handler.deleteUpstreamEndpoint)
	handler.mux.HandleFunc("DELETE /api/v1/captures/{captureKey}", handler.deleteCapture)
	handler.mux.HandleFunc("GET /api/v1/evidence/actions/clear", handler.previewArchiveClear)
	handler.mux.HandleFunc("POST /api/v1/evidence/actions/clear", handler.clearArchive)
	handler.mux.HandleFunc("PUT /api/v1/provider-accounts/{accountId}/credential", handler.replaceProviderAccountCredential)
	handler.mux.HandleFunc("POST /api/v1/provider-accounts/{accountId}/credential/refresh", handler.refreshProviderAccountCredential)
	handler.mux.HandleFunc("PUT /api/v1/provider-accounts/{accountId}/associations/{endpointId}", handler.setProviderAccountAssociation)
	handler.mux.HandleFunc("GET /api/v1/environments/{environmentId}", handler.getEnvironment)
	if handler.dryRun != nil {
		handler.mux.HandleFunc("POST /api/v1/environments/{environmentId}/actions/dry-run", handler.dryRunEnvironment)
	}
	handler.mux.HandleFunc("GET /api/v1/environments/{environmentId}/draft", handler.getEnvironmentDraft)
	handler.mux.HandleFunc("PUT /api/v1/environments/{environmentId}/draft", handler.putEnvironmentDraft)
	handler.mux.HandleFunc("POST /api/v1/environments/{environmentId}/draft/actions/preview", handler.previewEnvironmentDraft)
	handler.mux.HandleFunc("POST /api/v1/environments/{environmentId}/draft/actions/publish", handler.publishEnvironmentDraft)
	handler.mux.HandleFunc(
		"PUT /api/v1/environments/{environmentId}/routes/{routeId}/active-account",
		handler.activateEnvironmentRouteAccount,
	)
	handler.mux.HandleFunc("GET /api/v1/environments/{environmentId}/revisions/{environmentRevision}", handler.getEnvironmentRevision)
	handler.mux.HandleFunc("GET /api/v1/activities", handler.listActivities)
	handler.mux.HandleFunc("GET /api/v1/activities/summary", handler.summarizeActivities)
	handler.mux.HandleFunc("GET /api/v1/scripts/activity", handler.summarizeScriptActivity)
	handler.mux.HandleFunc("GET /api/v1/evidence/search", handler.searchActivities)
	handler.mux.HandleFunc("GET /api/v1/conversations", handler.listConversations)
	handler.mux.HandleFunc(
		"GET /api/v1/exchanges/{exchangeId}",
		handler.getExchange,
	)
	handler.mux.HandleFunc("GET /api/v1/exchanges/{exchangeId}/tool-results", handler.getToolResults)
	if handler.rawEvidence != nil {
		handler.mux.HandleFunc(
			"GET /api/v1/exchanges/{exchangeId}/raw-evidence",
			handler.listRawEvidence,
		)
		handler.mux.HandleFunc(
			"POST /api/v1/raw-evidence/{envelopeId}/actions/reveal",
			handler.revealRawEvidence,
		)
		handler.mux.HandleFunc("POST /api/v1/raw-evidence/{envelopeId}/actions/reveal-header", handler.revealRawHeader)
	}
	handler.mux.HandleFunc("GET /api/v1/connections", handler.listConnections)
	handler.mux.HandleFunc(
		"GET /api/v1/egress-attempts",
		handler.listEgressAttempts,
	)
	handler.mux.HandleFunc(
		"GET /api/v1/connections/{connectionId}",
		handler.getConnection,
	)
	handler.mux.HandleFunc(
		"GET /api/v1/policies/connections",
		handler.getConnectionRules,
	)
	handler.mux.HandleFunc(
		"PATCH /api/v1/policies/connections",
		handler.replaceConnectionRules,
	)
	handler.mux.HandleFunc("/api/v1/policies/connections", handler.invalidRoute)
	handler.mux.HandleFunc("GET /api/v1/captures", handler.listCaptures)
	handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}", handler.getCapture)
	handler.mux.HandleFunc("GET "+NativeAllApprovalsPath, handler.listAllNativeApprovals)
	handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}/native-tools/approvals", handler.listNativeApprovals)
	handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}/native-tools/operations", handler.listNativeOperations)
	handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}/native-tools/operations/{operationId}", handler.getNativeOperation)
	handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}/native-tools/operations/{operationId}/content", handler.getNativeContent)
	handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}/native-tools/approvals/{approvalId}", handler.getNativeApproval)
	handler.mux.HandleFunc("POST /api/v1/captures/{captureKey}/native-tools/approvals/{approvalId}/actions/decide", handler.decideNativeApproval)
	handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}/environment-assignment", handler.getCaptureEnvironmentAssignment)
	handler.mux.HandleFunc("GET /api/v1/captures/{captureKey}/client-protections", handler.getCaptureClientProtections)
	handler.mux.HandleFunc(
		"POST /api/v1/captures/{captureKey}/environment-assignment/actions/apply-latest",
		handler.applyLatestCaptureEnvironment,
	)
	handler.mux.HandleFunc("GET /api/v1/approvals", handler.listApprovals)
	handler.mux.HandleFunc(
		"GET /api/v1/approvals/{approvalId}",
		handler.getApproval,
	)
	handler.mux.HandleFunc(
		"POST /api/v1/approvals/{approvalId}/actions/decide",
		handler.decideApproval,
	)
	handler.mux.HandleFunc("/api/v1/status", handler.invalidRoute)
	handler.mux.HandleFunc("/api/v1/offline-hold", handler.invalidRoute)
	handler.mux.HandleFunc(
		"/api/v1/offline-hold/actions/{action}",
		handler.invalidRoute,
	)
	handler.mux.HandleFunc("/api/v1/activities", handler.invalidRoute)
	handler.mux.HandleFunc("/api/v1/evidence/search", handler.invalidRoute)
	handler.mux.HandleFunc(
		"/api/v1/exchanges/{exchangeId}",
		handler.invalidRoute,
	)
	handler.mux.HandleFunc(
		"/api/v1/exchanges/{exchangeId}/raw-evidence",
		handler.invalidRoute,
	)
	handler.mux.HandleFunc(
		"/api/v1/raw-evidence/{envelopeId}/actions/{action}",
		handler.invalidRoute,
	)
	handler.mux.HandleFunc("/api/v1/connections", handler.invalidRoute)
	handler.mux.HandleFunc(
		"/api/v1/connections/{connectionId}",
		handler.invalidRoute,
	)
	handler.mux.HandleFunc("/api/v1/approvals", handler.invalidRoute)
	handler.mux.HandleFunc("/api/v1/message-transforms/", handler.invalidRoute)
	handler.mux.HandleFunc("/api/v1/account-selectors/", handler.invalidRoute)
	handler.mux.HandleFunc("/api/v1/code-library", handler.invalidRoute)
	handler.mux.HandleFunc("/api/v1/code-library/", handler.invalidRoute)
	handler.mux.HandleFunc("/api/v1/provider-accounts", handler.invalidRoute)
	handler.mux.HandleFunc("/api/v1/provider-accounts/{accountId}", handler.invalidRoute)
	handler.mux.HandleFunc("/api/v1/provider-accounts/{accountId}/{remainder}", handler.invalidRoute)
	handler.mux.HandleFunc(
		"/api/v1/approvals/{approvalId}",
		handler.invalidRoute,
	)
	handler.mux.HandleFunc(
		"/api/v1/approvals/{approvalId}/actions/{action}",
		handler.invalidRoute,
	)
	handler.mux.HandleFunc("/", handler.invalidRoute)
	return handler, nil
}

func (handler *Handler) ServeHTTP(
	writer http.ResponseWriter,
	request *http.Request,
) {
	handler.mux.ServeHTTP(writer, request)
}

func (handler *Handler) RequiredScope(request *http.Request) Scope {
	if request == nil {
		return ""
	}
	if strings.HasPrefix(request.URL.Path, "/api/v1/provider-accounts/") && strings.HasSuffix(request.URL.Path, "/account-facts") {
		return ScopeWrite
	}
	// Login links contain state: reading them also requires the initiating
	// write session, never a read-only management token.
	if request.URL.Path == CodexLoginPath || strings.HasPrefix(request.URL.Path, CodexLoginPath+"/") {
		return ScopeWrite
	}
	switch {
	case request.Method == http.MethodGet:
		return ScopeRead
	case request.Method == http.MethodPut ||
		request.Method == http.MethodPost ||
		request.Method == http.MethodPatch ||
		request.Method == http.MethodDelete:
		return ScopeWrite
	default:
		return ""
	}
}

func (handler *Handler) getStatus(
	writer http.ResponseWriter,
	request *http.Request,
) {
	status := handler.status.Status()
	// Older clients use a closed status DTO. Diagnostics are explicit opt-in;
	// newer clients talking to older servers safely receive the baseline shape.
	values, err := url.ParseQuery(request.URL.RawQuery)
	if err != nil || len(values["recordingDiagnostics"]) != 1 || values.Get("recordingDiagnostics") != "1" {
		status.RecordingMaintenanceFailure = nil
	}
	writeJSON(writer, http.StatusOK, StatusResponse{
		NetworkAccess: handler.networkAccess,
		Generation:    status.InstanceID,
		Ready:         handler.readiness.Ready(),
		APIVersion:    "v1",
		ProductBuild:  productbuild.Label(),
		StatusKey:     "runtime.state." + string(status.State),
		Runtime:       status,
	})
}

func (handler *Handler) getOfflineHold(
	writer http.ResponseWriter,
	_ *http.Request,
) {
	writeJSON(writer, http.StatusOK, handler.offline.OfflineHoldSnapshot())
}

func (handler *Handler) enterOfflineHold(
	writer http.ResponseWriter,
	request *http.Request,
) {
	handler.offlineMutation(writer, request, "enter", func(
		ctx context.Context,
		expected uint64,
	) (offlinehold.Snapshot, error) {
		return handler.offline.EnterOfflineHold(ctx, expected)
	})
}

func (handler *Handler) resumeOfflineHold(
	writer http.ResponseWriter,
	request *http.Request,
) {
	handler.offlineMutation(writer, request, "resume", func(
		ctx context.Context,
		expected uint64,
	) (offlinehold.Snapshot, error) {
		return handler.offline.ResumeOfflineHold(ctx, expected)
	})
}

func (handler *Handler) offlineMutation(
	writer http.ResponseWriter,
	request *http.Request,
	action string,
	run func(context.Context, uint64) (offlinehold.Snapshot, error),
) {
	expected, key, err := mutationHeaders(request)
	if err != nil || !emptyBody(request.Body) {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	fingerprint := sha256.Sum256([]byte(
		request.Method + "\x00" + request.URL.Path + "\x00" +
			strconv.FormatUint(expected, 10),
	))
	response, err := handler.idempotent.execute(
		request.Context(),
		key,
		fingerprint,
		func() cachedResponse {
			snapshot, actionErr := run(request.Context(), expected)
			if actionErr != nil &&
				!(action == "resume" &&
					snapshot.State == offlinehold.StateHeld &&
					snapshot.LastProbeReason != "") {
				return problemResponse(classifyOfflineError(actionErr))
			}
			kind := activity.KindOfflineHoldEntered
			if action == "resume" {
				kind = activity.KindOfflineHoldResumed
			}
			status := activity.StatusSucceeded
			reason := ""
			if actionErr != nil {
				status = activity.StatusFailed
				reason = string(snapshot.LastProbeReason)
			}
			handler.recordActivity(request.Context(), activity.Event{
				Kind:       kind,
				SubjectID:  strconv.FormatUint(snapshot.Revision, 10),
				Status:     status,
				ReasonCode: reason,
			})
			return jsonResponse(http.StatusOK, snapshot)
		},
	)
	if err != nil {
		writeProblem(writer, http.StatusConflict, ReasonRevisionConflict)
		return
	}
	writeCached(writer, response)
}

func (handler *Handler) listActivities(
	writer http.ResponseWriter,
	request *http.Request,
) {
	query, err := parseActivityListQuery(request.URL.RawQuery, handler.activityInspection)
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	check, err := inspectionResponseBoundary(request.Context(), handler.activities, handler.contents)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	// An exact Conversation already has a durable projection. Refreshing it
	// with an empty Capture ID would scan every retained run, including local
	// Agent logs, before returning this one timeline. The Conversation directory
	// owns identity enrichment; exact timeline reads consume its projection.
	page, err := handler.activities.ListExchanges(
		request.Context(),
		activity.PageRequest{
			BeforeSequence:           query.beforeSequence,
			Cursor:                   query.cursor,
			Limit:                    query.limit,
			CaptureRunID:             query.captureRunID,
			ManualCaptureID:          query.manualCaptureID,
			EnvironmentID:            query.environmentID,
			ConversationProjectionID: query.conversationID,
		},
	)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	view, err := activityPageOf(page)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	if err := handler.attachActivityIdentities(request.Context(), page, &view); err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	if err := handler.attachActivityRequestPreviews(request.Context(), &view); err != nil && handler.activityInspection {
		writeInspectionProblem(writer, err)
		return
	}
	for _, item := range view.Items {
		includeInspectionExpiry(&view.inspectionExpiresAt, item.inspectionExpiresAt)
	}
	writeInspectionJSON(writer, view, handler.activityExpiryCheck(check, view.inspectionExpiresAt))
	if query.conversationID == "" {
		handler.scheduleConversationIndex(activity.ConversationIndexRequest{
			Limit:           1,
			CaptureRunID:    query.captureRunID,
			ManualCaptureID: query.manualCaptureID,
		})
	}
}

func (handler *Handler) listConversations(
	writer http.ResponseWriter,
	request *http.Request,
) {
	values := request.URL.Query()
	limit := 50
	var err error
	if values.Has("limit") {
		limit, err = strconv.Atoi(values.Get("limit"))
	}
	before := int64(0)
	cursor := ""
	if values.Has("cursor") {
		if handler.activityInspection {
			cursor = values.Get("cursor")
		} else {
			before, err = parseConversationCursor(values.Get("cursor"))
		}
	}
	if err != nil || limit < 1 || limit > activity.MaxPageSize ||
		!onlyQueryKeys(
			values,
			"limit",
			"cursor",
			"captureRunId",
			"manualCaptureId",
		) {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	indexRequest := activity.ConversationIndexRequest{
		BeforeFirstSequence: before,
		Cursor:              cursor,
		Limit:               limit,
		CaptureRunID:        values.Get("captureRunId"),
		ManualCaptureID:     values.Get("manualCaptureId"),
	}
	if indexRequest.Validate() != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	check, err := inspectionResponseBoundary(request.Context(), handler.activities, handler.contents)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	page, err := handler.activities.ListConversations(
		request.Context(),
		indexRequest,
	)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	view, err := conversationPageOf(page)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	if err := handler.attachConversationIdentities(request.Context(), page, &view); err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	// The directory and selected request page must agree about retained bodies.
	// One bounded metadata read; never load conversation content to pick a tab.
	if len(view.Items) != 0 {
		ids := make([]string, len(view.Items))
		for index := range view.Items {
			ids[index] = view.Items[index].Latest.ID
		}
		available, expiry, err := handler.activityBodyAvailability(request.Context(), ids)
		if err != nil && handler.activityInspection {
			writeInspectionProblem(writer, err)
			return
		}
		includeInspectionExpiry(&view.inspectionExpiresAt, expiry)
		if err == nil {
			for index := range view.Items {
				if exists, known := available[ids[index]]; known {
					view.Items[index].Latest.ContentAvailable = &exists
				}
			}
		}
	}
	for _, item := range view.Items {
		includeInspectionExpiry(&view.inspectionExpiresAt, item.Latest.inspectionExpiresAt)
	}
	writeInspectionJSON(writer, view, handler.activityExpiryCheck(check, view.inspectionExpiresAt))
	handler.scheduleConversationIndex(indexRequest)
}

func (handler *Handler) scheduleConversationIndex(
	request activity.ConversationIndexRequest,
) {
	if handler.conversationIndexer == nil || request.Validate() != nil ||
		request.ManualCaptureID != "" {
		return
	}
	scope := request.CaptureRunID
	now := handler.clock.Now()
	handler.indexMu.Lock()
	if handler.indexing ||
		(scope == handler.indexScope && now.Sub(handler.indexStart) < 5*time.Second) {
		handler.indexMu.Unlock()
		return
	}
	handler.indexing = true
	handler.indexScope = scope
	handler.indexStart = now
	handler.indexMu.Unlock()
	// Client-local state is enrichment rather than Activity authority. A file
	// being appended, moved, or temporarily unavailable must never turn the
	// audit journal into a slow or failed response. Bound the detached work so
	// a stopped Runtime cannot retain an unbounded client-log scan.
	go func() {
		defer func() {
			handler.indexMu.Lock()
			handler.indexing = false
			handler.indexMu.Unlock()
		}()
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		watermark, err := handler.conversationIndexWatermark(ctx, request.CaptureRunID)
		if err != nil {
			log.Printf("Conversation index watermark for Capture Run %s failed: %v", request.CaptureRunID, err)
			return
		}
		handler.indexMu.Lock()
		idle := scope == handler.indexIdleScope && watermark == handler.indexIdleWatermark
		handler.indexMu.Unlock()
		if idle {
			return
		}
		if err := handler.conversationIndexer.Reindex(ctx, request); err != nil {
			if !errors.Is(err, context.DeadlineExceeded) && !errors.Is(err, context.Canceled) {
				log.Printf("Conversation index pass for Capture Run %s failed: %v", request.CaptureRunID, err)
			}
			return
		}
		// A partial 10k repair must keep scheduling. Only latch idle after the
		// indexer reports this Capture's cursor is fully caught up.
		if progress, ok := handler.conversationIndexer.(interface {
			CaptureRunCaughtUp(string) bool
		}); ok && !progress.CaptureRunCaughtUp(scope) {
			return
		}
		handler.indexMu.Lock()
		handler.indexIdleScope = scope
		handler.indexIdleWatermark = watermark
		handler.indexMu.Unlock()
	}()
}

// conversationIndexWatermark binds the newest retained publication to its
// inspection version, including an empty or filtered page. Legacy composition
// keeps its local sequence watermark.
func (handler *Handler) conversationIndexWatermark(ctx context.Context, captureRunID string) (string, error) {
	var token recording.InspectionToken
	var boundary recording.InspectionBoundary
	if handler.activityInspection {
		boundary = handler.activities.(recording.InspectionBoundary)
		var err error
		token, err = boundary.Begin(ctx)
		if err != nil {
			return "", err
		}
	}
	page, err := handler.activities.ListExchanges(ctx, activity.PageRequest{Limit: 1, CaptureRunID: captureRunID})
	if err != nil {
		return "", err
	}
	if boundary != nil {
		if err := boundary.Check(ctx, token); err != nil {
			return "", err
		}
		encoded, err := json.Marshal(token)
		if err != nil {
			return "", err
		}
		position := page.NextCursor
		if len(page.Items) > 0 {
			position = page.Items[0].InspectionCursor
			if position == "" {
				return "", recording.ErrInspectionCursor
			}
		}
		return string(encoded) + "\x00" + position, nil
	}
	if len(page.Items) == 0 {
		return "", nil
	}
	return strconv.FormatInt(page.Items[0].Sequence, 10), nil
}

func (handler *Handler) attachActivityIdentities(
	ctx context.Context,
	page activity.Page,
	view *ActivityPage,
) error {
	if (handler.conversationIndexer == nil && handler.conversationIdentityInspection == nil) || view == nil {
		return nil
	}
	if len(page.Items) != len(view.Items) {
		return errors.New("Activity identity projection length does not match")
	}
	for index, record := range page.Items {
		identityResult, err := handler.inspectConversationIdentity(ctx, record.SubjectID)
		identity := identityResult.Identity
		switch {
		case err == nil:
			if err := view.Items[index].Conversation.attachIdentity(identity); err != nil {
				return err
			}
			if view.Items[index].Conversation.ClientIdentity != nil {
				includeInspectionExpiry(&view.Items[index].inspectionExpiresAt, identityResult.InspectionExpiresAt)
			}
			if err := view.Items[index].Validate(); err != nil {
				return err
			}
		case errors.Is(err, activity.ErrExchangeNotFound):
			continue
		default:
			return err
		}
	}
	return nil
}

func (handler *Handler) attachActivityRequestPreviews(
	ctx context.Context,
	view *ActivityPage,
) error {
	if view == nil || len(view.Items) == 0 {
		return nil
	}
	exchangeIDs := make([]string, len(view.Items))
	for index := range view.Items {
		exchangeIDs[index] = view.Items[index].ID
	}
	available, expiry, err := handler.activityBodyAvailability(ctx, exchangeIDs)
	if err != nil && handler.activityInspection {
		return err
	}
	includeInspectionExpiry(&view.inspectionExpiresAt, expiry)
	if err == nil {
		for index := range view.Items {
			if exists, known := available[view.Items[index].ID]; known {
				view.Items[index].ContentAvailable = &exists
			}
		}
	}
	previews, err := handler.contents.RequestPreviews(ctx, exchangeIDs)
	if err != nil {
		return err
	}
	for index := range view.Items {
		preview, exists := previews[view.Items[index].ID]
		if !exists {
			continue
		}
		if preview.Validate() != nil {
			continue
		}
		view.Items[index].RequestPreview = &preview
		includeInspectionExpiry(&view.Items[index].inspectionExpiresAt, preview.InspectionExpiresAt)
	}
	return nil
}

func (handler *Handler) attachConversationIdentities(
	ctx context.Context,
	page activity.ConversationPage,
	view *ConversationPage,
) error {
	if (handler.conversationIndexer == nil && handler.conversationIdentityInspection == nil) || view == nil {
		return nil
	}
	if len(page.Items) != len(view.Items) {
		return errors.New("Conversation identity projection length does not match")
	}
	for index, item := range page.Items {
		identityResult, err := handler.inspectConversationIdentity(ctx, item.Latest.SubjectID)
		identity := identityResult.Identity
		switch {
		case err == nil:
			if err := view.Items[index].Conversation.attachIdentity(identity); err != nil {
				return err
			}
			if err := view.Items[index].Latest.Conversation.attachIdentity(identity); err != nil {
				return err
			}
			if view.Items[index].Latest.Conversation.ClientIdentity != nil {
				includeInspectionExpiry(&view.Items[index].Latest.inspectionExpiresAt, identityResult.InspectionExpiresAt)
			}
			if err := view.Items[index].Latest.Validate(); err != nil {
				return err
			}
		case errors.Is(err, activity.ErrExchangeNotFound):
			continue
		default:
			return err
		}
	}
	return nil
}

func onlyQueryKeys(values url.Values, allowed ...string) bool {
	set := make(map[string]struct{}, len(allowed))
	for _, key := range allowed {
		set[key] = struct{}{}
	}
	for key, entries := range values {
		if _, found := set[key]; !found || len(entries) != 1 || entries[0] == "" {
			return false
		}
	}
	return true
}

func (handler *Handler) listConnections(
	writer http.ResponseWriter,
	request *http.Request,
) {
	values := request.URL.Query()
	for name, entries := range values {
		if (name != "limit" && name != "cursor" && name != "ingressId" && name != "view") ||
			len(entries) != 1 {
			writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
			return
		}
	}
	if entries, present := values["ingressId"]; present && entries[0] == "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	latestPerConnection := false
	if entries, present := values["view"]; present {
		if entries[0] != "latest" {
			writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
			return
		}
		latestPerConnection = true
	}
	limit, err := queryLimit(request, 50)
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	var before int64
	opaque := ""
	if raw := request.URL.Query().Get("cursor"); raw != "" {
		if _, independent := handler.connections.(recording.InspectionBoundary); independent {
			opaque = raw
		} else {
			before, err = connectionevent.ParseCursor(raw)
			if err != nil {
				writeProblem(
					writer,
					http.StatusUnprocessableEntity,
					ReasonInvalidRequest,
				)
				return
			}
		}
	}
	pageRequest := connectionevent.PageRequest{
		BeforeSequence:      before,
		Cursor:              opaque,
		Limit:               limit,
		IngressID:           values.Get("ingressId"),
		LatestPerConnection: latestPerConnection,
	}
	if err := pageRequest.Validate(); err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	check, err := inspectionResponseBoundary(request.Context(), handler.connections)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	page, err := handler.connections.List(request.Context(), pageRequest)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	writeInspectionJSON(writer, page, check)
}

func (handler *Handler) getConnection(
	writer http.ResponseWriter,
	request *http.Request,
) {
	check, err := inspectionResponseBoundary(request.Context(), handler.connections)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	timeline, err := handler.connections.Timeline(
		request.Context(),
		request.PathValue("connectionId"),
	)
	switch {
	case errors.Is(err, connectionevent.ErrNotFound):
		writeProblem(writer, http.StatusNotFound, ReasonConnectionNotFound)
	case err != nil:
		writeInspectionProblem(writer, err)
	default:
		writeInspectionJSON(writer, timeline, check)
	}
}

func (handler *Handler) listApprovals(
	writer http.ResponseWriter,
	request *http.Request,
) {
	limit, err := queryLimit(request, 50)
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	state := toolapproval.State(request.URL.Query().Get("state"))
	page, err := handler.approvals.ListApprovals(
		request.Context(),
		toolapproval.PageRequest{State: state, Limit: limit},
	)
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	writeJSON(writer, http.StatusOK, page)
}

func (handler *Handler) getApproval(
	writer http.ResponseWriter,
	request *http.Request,
) {
	view, err := handler.approvals.GetApproval(
		request.Context(),
		request.PathValue("approvalId"),
	)
	if err != nil {
		spec := problemSpec{
			status: http.StatusServiceUnavailable,
			reason: ReasonRuntimeUnavailable,
		}
		if errors.Is(err, toolapproval.ErrNotFound) {
			spec.status = http.StatusNotFound
			spec.reason = ReasonApprovalNotFound
		}
		writeProblem(writer, spec.status, spec.reason)
		return
	}
	writeJSON(writer, http.StatusOK, view)
}

func (handler *Handler) decideApproval(
	writer http.ResponseWriter,
	request *http.Request,
) {
	expected, key, err := mutationHeaders(request)
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	body, err := readJSONBody(request)
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	var input ApprovalDecisionInput
	if decodeStrictJSON(body, &input) != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	view, err := handler.approvals.DecideApproval(
		request.Context(),
		toolapproval.DecisionCommand{
			ApprovalID:       request.PathValue("approvalId"),
			ExpectedRevision: expected,
			IdempotencyKey:   key,
			Decision:         input.Decision,
			Scope:            input.Scope,
			ReasonCode:       input.ReasonCode,
		},
	)
	if err != nil {
		spec := problemSpec{
			status: http.StatusUnprocessableEntity,
			reason: ReasonInvalidRequest,
		}
		switch {
		case errors.Is(err, toolapproval.ErrNotFound):
			spec.status = http.StatusNotFound
			spec.reason = ReasonApprovalNotFound
		case errors.Is(err, toolapproval.ErrRevisionConflict):
			spec.status = http.StatusConflict
			spec.reason = ReasonRevisionConflict
		}
		writeProblem(writer, spec.status, spec.reason)
		return
	}
	status := activity.StatusSucceeded
	reason := ""
	if view.State == toolapproval.StateDenied {
		status = activity.StatusFailed
		reason = view.TerminalReason
	}
	handler.recordActivity(request.Context(), activity.Event{
		Kind:       activity.KindApprovalResolved,
		SubjectID:  view.ID,
		Status:     status,
		ReasonCode: reason,
	})
	writeJSON(writer, http.StatusOK, view)
}

func (handler *Handler) invalidRoute(
	writer http.ResponseWriter,
	_ *http.Request,
) {
	writeProblem(writer, http.StatusNotFound, ReasonRouteNotFound)
}

func (handler *Handler) recordActivity(
	parent context.Context,
	event activity.Event,
) {
	ctx, cancel := context.WithTimeout(
		context.WithoutCancel(parent),
		time.Second,
	)
	defer cancel()
	if handler.activityRecorder != nil {
		_, _ = handler.activityRecorder.Record(ctx, event)
	}
}

type problemSpec struct {
	status int
	reason ReasonCode
	detail string
}

func classifyEnvironmentError(err error) problemSpec {
	switch {
	case errors.Is(err, environment.ErrUpstreamEndpointStale):
		return problemSpec{
			status: http.StatusUnprocessableEntity,
			reason: ReasonEnvironmentUpstreamStale,
		}
	case errors.Is(err, environment.ErrEnvironmentNotFound):
		return problemSpec{
			status: http.StatusNotFound,
			reason: ReasonEnvironmentNotFound,
		}
	case errors.Is(err, environment.ErrDraftNotFound):
		return problemSpec{
			status: http.StatusNotFound,
			reason: ReasonEnvironmentDraftNotFound,
		}
	case errors.Is(err, environment.ErrTranslatedChatGPTRoute):
		// Also an ErrInvalidEnvironment, so it is checked first.
		return problemSpec{
			status: http.StatusUnprocessableEntity,
			reason: ReasonEnvironmentChatGPTPlanNativeOnly,
		}
	case errors.Is(err, protocolspec.ErrUnsupportedCodecPair):
		// A route asks for a translation this build does not have: the
		// configuration is at fault, not the runtime.
		return problemSpec{
			status: http.StatusUnprocessableEntity,
			reason: ReasonEnvironmentTranslationUnavailable,
		}
	case errors.Is(err, environment.ErrInvalidEnvironment),
		errors.Is(err, environment.ErrInvalidTransition):
		return problemSpec{
			status: http.StatusUnprocessableEntity,
			reason: ReasonInvalidRequest,
		}
	case errors.Is(err, environment.ErrRevisionConflict):
		return problemSpec{
			status: http.StatusConflict,
			reason: ReasonRevisionConflict,
		}
	case errors.Is(err, environment.ErrSystemEnvironment):
		return problemSpec{
			status: http.StatusConflict,
			reason: ReasonEnvironmentSystemOwned,
		}
	case errors.Is(err, environment.ErrPreviewStale):
		return problemSpec{
			status: http.StatusConflict,
			reason: ReasonEnvironmentPreviewStale,
		}
	case errors.Is(err, environment.ErrProjectionUnavailable),
		errors.Is(err, environment.ErrProjectionNotRestored),
		errors.Is(err, environment.ErrTransitionUnavailable),
		errors.Is(err, environment.ErrCommitOutcomeUnknown):
		return problemSpec{status: http.StatusServiceUnavailable, reason: ReasonProjectionUnavailable}
	default:
		return problemSpec{status: http.StatusServiceUnavailable, reason: ReasonRuntimeUnavailable}
	}
}

func classifyOfflineError(err error) problemSpec {
	spec := problemSpec{
		status: http.StatusConflict,
		reason: ReasonRevisionConflict,
	}
	if errors.Is(err, offlinehold.ErrInvalidRequest) {
		spec.status = http.StatusUnprocessableEntity
		spec.reason = ReasonInvalidRequest
	} else if errors.Is(err, offlinehold.ErrCoordinatorStopping) {
		spec.status = http.StatusServiceUnavailable
		spec.reason = ReasonRuntimeUnavailable
	}
	return spec
}

func mutationHeaders(request *http.Request) (uint64, string, error) {
	rawRevision := request.Header.Get("If-Match")
	key := request.Header.Get("Idempotency-Key")
	if rawRevision == "" ||
		len(key) < minIdempotencyBytes ||
		len(key) > maxIdempotencyBytes ||
		strings.TrimSpace(key) != key {
		return 0, "", errors.New("mutation headers are invalid")
	}
	revision, err := strconv.ParseUint(rawRevision, 10, 64)
	if err != nil {
		return 0, "", errors.New("If-Match is invalid")
	}
	return revision, key, nil
}

func readJSONBody(request *http.Request) ([]byte, error) {
	if request == nil || request.Body == nil {
		return nil, errors.New("JSON body is missing")
	}
	mediaType, _, err := mime.ParseMediaType(request.Header.Get("Content-Type"))
	if err != nil || mediaType != "application/json" {
		return nil, errors.New("JSON Content-Type is invalid")
	}
	body, err := io.ReadAll(io.LimitReader(request.Body, maxControlBodyBytes+1))
	if err != nil || len(body) == 0 || len(body) > maxControlBodyBytes {
		return nil, errors.New("JSON body is invalid")
	}
	return body, nil
}

func decodeStrictJSON(body []byte, output any) error {
	decoder := json.NewDecoder(bytes.NewReader(body))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(output); err != nil {
		return err
	}
	var trailing any
	if err := decoder.Decode(&trailing); !errors.Is(err, io.EOF) {
		return errors.New("JSON body contains trailing data")
	}
	return nil
}

func emptyBody(body io.Reader) bool {
	if body == nil {
		return true
	}
	data, err := io.ReadAll(io.LimitReader(body, 1))
	return err == nil && len(data) == 0
}

func queryLimit(request *http.Request, fallback int) (int, error) {
	raw := request.URL.Query().Get("limit")
	if raw == "" {
		return fallback, nil
	}
	limit, err := strconv.Atoi(raw)
	if err != nil || limit <= 0 || limit > 200 {
		return 0, errors.New("page limit is invalid")
	}
	return limit, nil
}

func jsonResponse(status int, value any) cachedResponse {
	body, err := json.Marshal(value)
	if err != nil {
		return problemResponse(problemSpec{
			status: http.StatusInternalServerError,
			reason: ReasonRuntimeUnavailable,
		})
	}
	body = append(body, '\n')
	return cachedResponse{
		status:      status,
		contentType: "application/json",
		body:        body,
	}
}

func problemResponse(spec problemSpec) cachedResponse {
	body, _ := json.Marshal(problemBody(spec.status, spec.reason, spec.detail))
	return cachedResponse{
		status:      spec.status,
		contentType: "application/problem+json",
		body:        append(body, '\n'),
	}
}

func writeProblem(
	writer http.ResponseWriter,
	status int,
	reason ReasonCode,
) {
	writeCached(writer, problemResponse(problemSpec{
		status: status,
		reason: reason,
	}))
}

func problemBody(status int, reason ReasonCode, detail string) any {
	return struct {
		Type   string     `json:"type"`
		Title  string     `json:"title"`
		Status int        `json:"status"`
		Code   ReasonCode `json:"code"`
		Detail string     `json:"detail,omitempty"`
	}{
		Type:   "urn:vibermate:error:" + strings.ReplaceAll(string(reason), "_", "-"),
		Title:  http.StatusText(status),
		Status: status,
		Code:   reason,
		Detail: detail,
	}
}

func writeJSON(writer http.ResponseWriter, status int, value any) {
	writeCached(writer, jsonResponse(status, value))
}

func writeCached(writer http.ResponseWriter, response cachedResponse) {
	writer.Header().Set("Content-Type", response.contentType)
	writer.Header().Set("Cache-Control", "no-store")
	writer.WriteHeader(response.status)
	_, _ = writer.Write(response.body)
}

// listEgressAttempts serves the per-request half of the audit. A connection
// answers who connected where from here; this answers where each request
// actually went, which a persistent connection cannot express.
func (handler *Handler) listEgressAttempts(
	writer http.ResponseWriter,
	request *http.Request,
) {
	if !onlyQueryKeys(request.URL.Query(), "limit", "cursor", "connectionId", "exchangeId", "parentKind", "parentId", "purpose", "proxyId") {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	limit, err := queryLimit(request, egressaudit.DefaultPageLimit)
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	pageRequest, err := (egressaudit.PageRequest{
		Limit:        limit,
		AfterCursor:  request.URL.Query().Get("cursor"),
		ConnectionID: request.URL.Query().Get("connectionId"),
		ExchangeID:   request.URL.Query().Get("exchangeId"),
		ParentKind:   egressaudit.ParentKind(request.URL.Query().Get("parentKind")),
		ParentID:     request.URL.Query().Get("parentId"),
		Purpose:      egressaudit.EgressPurpose(request.URL.Query().Get("purpose")),
		ProxyID:      request.URL.Query().Get("proxyId"),
	}).Normalized()
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	check, err := inspectionResponseBoundary(request.Context(), handler.egress)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	page, err := handler.egress.List(request.Context(), pageRequest)
	if err != nil {
		writeInspectionProblem(writer, err)
		return
	}
	// An attempt is immutable evidence with unexported fields, so it is
	// rendered through its explicit contract rather than serialized directly.
	writeInspectionJSON(writer, egressaudit.PageViewOf(page), check)
}

func nativeAuthorityDependency(o Options) nativetool.AuthorityRepository {
	if o.NativeAuthority != nil {
		return o.NativeAuthority
	}
	// Explicit transitional composition: current authority wins; optional
	// history remains separately reachable through the legacy inspection field.
	authority, _ := o.NativeTools.(nativetool.AuthorityRepository)
	return authority
}
