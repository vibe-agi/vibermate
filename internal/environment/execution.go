package environment

import (
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"

	"github.com/vibe-agi/vibermate/internal/accountselector"
	"github.com/vibe-agi/vibermate/internal/codelibrary"
	"github.com/vibe-agi/vibermate/internal/egressnetwork"
	"github.com/vibe-agi/vibermate/internal/egressprofile"
	"github.com/vibe-agi/vibermate/internal/messagetransform"
	"github.com/vibe-agi/vibermate/internal/originidentity"
	"github.com/vibe-agi/vibermate/internal/protocolspec"
	"github.com/vibe-agi/vibermate/internal/upstreamendpoint"
	"github.com/vibe-agi/vibermate/internal/wireprofile"
)

var (
	ErrCompilerUnavailable      = errors.New("Environment compiler dependencies are unavailable")
	ErrClientProtocolNotMatched = errors.New("request does not match an Environment client protocol")
	ErrClientProtocolAmbiguous  = errors.New("request matches more than one Environment client protocol")
	ErrRouteOutsideRouteSet     = errors.New("route is outside the frozen RouteSet")
	ErrUnsupportedPluginBinding = errors.New("plugin bindings are not executable in this runtime slice")
	ErrAccountReadAmbiguous     = errors.New("account read requires one fixed account on one frozen route")
	// ErrTranslatedChatGPTRoute refuses a route that would send another
	// dialect's requests to a ChatGPT plan. Compile errors wrap it together
	// with ErrInvalidEnvironment; Restore never returns it.
	ErrTranslatedChatGPTRoute = errors.New("a ChatGPT plan serves only clients of its own protocol")
)

// chatGPTRealmID is the realm of the built-in ChatGPT service. Custom
// services get their own ID as realm, so only the host check below can catch
// a custom service pointed at chatgpt.com.
const chatGPTRealmID = "openai.chatgpt"

type ProtocolCatalog interface {
	Resolve(protocolspec.Dialect, protocolspec.Dialect) (protocolspec.CodecPlan, error)
	OperationsForDialect(protocolspec.Dialect) ([]protocolspec.ClientOperationDefinition, error)
}

type WireProfileCatalog interface {
	Resolve(wireprofile.UpstreamWireProfileRef) (wireprofile.CompiledUpstreamWireProfile, error)
}

type Compiler struct {
	accounts     AccountCatalog
	endpoints    upstreamendpoint.Catalog
	protocols    ProtocolCatalog
	wireProfiles WireProfileCatalog
}

func NewCompiler(
	accounts AccountCatalog,
	endpoints upstreamendpoint.Catalog,
	protocols ProtocolCatalog,
	wireProfiles WireProfileCatalog,
) (Compiler, error) {
	if protocols == nil || wireProfiles == nil {
		return Compiler{}, ErrCompilerUnavailable
	}
	return Compiler{
		accounts: accounts, endpoints: endpoints, protocols: protocols, wireProfiles: wireProfiles,
	}, nil
}

type CompiledAccountReference struct {
	ID                       string
	Revision                 Revision
	DisplayName              string
	UpstreamEndpointID       string
	UpstreamEndpointRevision Revision
	RealmID                  string
}

type CompiledAccountPolicy struct {
	revision Revision
	mode     AccountSelectionMode
	fixed    *CompiledAccountReference
	accounts []CompiledAccountReference
	selector *codelibrary.AccountSelectorRevision
	program  accountselector.Program
}

func (policy CompiledAccountPolicy) Revision() Revision         { return policy.revision }
func (policy CompiledAccountPolicy) Mode() AccountSelectionMode { return policy.mode }
func (policy CompiledAccountPolicy) IsManual() bool {
	return policy.mode == AccountSelectionOriginal || policy.mode == AccountSelectionFixed && policy.fixed != nil
}
func (policy CompiledAccountPolicy) FixedAccount() (CompiledAccountReference, bool) {
	if policy.fixed == nil {
		return CompiledAccountReference{}, false
	}
	return *policy.fixed, true
}
func (policy CompiledAccountPolicy) Accounts() []CompiledAccountReference {
	return slices.Clone(policy.accounts)
}
func (policy CompiledAccountPolicy) SelectorID() codelibrary.AccountSelectorID {
	if policy.selector == nil {
		return ""
	}
	return policy.selector.ID
}
func (policy CompiledAccountPolicy) SelectorRevision() codelibrary.Revision {
	if policy.selector == nil {
		return 0
	}
	return policy.selector.Revision
}
func (policy CompiledAccountPolicy) NewSelectorTurn(
	metadata accountselector.RuntimeMetadata,
) (*accountselector.Turn, error) {
	if policy.mode != AccountSelectionJavaScript || policy.selector == nil {
		return nil, fmt.Errorf("%w: Account Selector is not configured", ErrInvalidEnvironment)
	}
	accounts := make([]accountselector.Account, len(policy.accounts))
	for index, account := range policy.accounts {
		accounts[index] = accountselector.Account{ID: account.ID, DisplayName: account.DisplayName}
	}
	return policy.program.NewTurn(accountselector.TurnOptions{Runtime: metadata, Accounts: accounts})
}

type CompiledRoutePlan struct {
	id                     UpstreamRouteID
	revision               Revision
	target                 ProviderTarget
	backend                protocolspec.Dialect
	codec                  protocolspec.CodecPlan
	accountPolicy          CompiledAccountPolicy
	allowAccountHistory    bool
	allowTranslatedChatGPT bool
	modelPolicy            ModelPolicy
	wireProfile            wireprofile.CompiledUpstreamWireProfile
}

func (route CompiledRoutePlan) ID() UpstreamRouteID                   { return route.id }
func (route CompiledRoutePlan) Revision() Revision                    { return route.revision }
func (route CompiledRoutePlan) BackendProtocol() protocolspec.Dialect { return route.backend }
func (route CompiledRoutePlan) CodecPlan() protocolspec.CodecPlan     { return route.codec }
func (route CompiledRoutePlan) AccountPolicy() CompiledAccountPolicy {
	return cloneCompiledAccountPolicy(route.accountPolicy)
}

func (route CompiledRoutePlan) AllowsAccountHistory() bool    { return route.allowAccountHistory }
func (route CompiledRoutePlan) AllowsTranslatedChatGPT() bool { return route.allowTranslatedChatGPT }

// ResolveModelMapping applies this compiled Route's requested-model mappings
// (exact first, then the most specific glob) without exposing the
// control-plane policy representation to the Exchange hot path. An absent
// mapping preserves the requested identifier.
func (route CompiledRoutePlan) ResolveModelMapping(requested string) (string, bool) {
	return route.modelPolicy.ResolveMapping(requested)
}

// ModelAliases returns a detached view of the exact route mappings used when
// presenting provider model capabilities under client-facing identifiers. Glob
// mappings are left out: a pattern names no single client model to advertise.
func (route CompiledRoutePlan) ModelAliases() []ModelMapping {
	var aliases []ModelMapping
	for _, mapping := range route.modelPolicy.Mappings {
		if mapping.Match == ModelMatchExact {
			aliases = append(aliases, mapping)
		}
	}
	return aliases
}

func (route CompiledRoutePlan) WireProfile() wireprofile.CompiledUpstreamWireProfile {
	return route.wireProfile
}
func (route CompiledRoutePlan) ProviderTarget() ProviderTarget {
	return cloneProviderTarget(route.target)
}

type CompiledRouteSet struct {
	id         string
	revision   Revision
	defaultID  UpstreamRouteID
	candidates []UpstreamRouteID
	routes     map[UpstreamRouteID]CompiledRoutePlan
}

func (set CompiledRouteSet) ID() string                      { return set.id }
func (set CompiledRouteSet) Revision() Revision              { return set.revision }
func (set CompiledRouteSet) DefaultRouteID() UpstreamRouteID { return set.defaultID }
func (set CompiledRouteSet) CandidateRouteIDs() []UpstreamRouteID {
	return slices.Clone(set.candidates)
}
func (set CompiledRouteSet) Select(id UpstreamRouteID) (CompiledRoutePlan, error) {
	if !slices.Contains(set.candidates, id) {
		return CompiledRoutePlan{}, fmt.Errorf("%w: routeId=%q", ErrRouteOutsideRouteSet, id)
	}
	route, exists := set.routes[id]
	if !exists {
		return CompiledRoutePlan{}, fmt.Errorf("%w: routeId=%q", ErrRouteOutsideRouteSet, id)
	}
	return cloneCompiledRoute(route), nil
}
func (set CompiledRouteSet) DefaultRoute() (CompiledRoutePlan, error) {
	return set.Select(set.defaultID)
}

type CompiledProtocolPlan struct {
	id                  ClientProtocolPlanID
	revision            Revision
	dialect             protocolspec.Dialect
	adapterPolicy       ClientAdapterPolicy
	operations          []protocolspec.ClientOperationDefinition
	destinationKind     DestinationKind
	egressProfile       egressprofile.Choice
	transformPipeline   messagetransform.Pipeline
	originalCodec       protocolspec.CodecPlan
	originalWireProfile wireprofile.CompiledUpstreamWireProfile
	upstreamRouteSet    *CompiledRouteSet
}

func (plan CompiledProtocolPlan) ID() ClientProtocolPlanID            { return plan.id }
func (plan CompiledProtocolPlan) Revision() Revision                  { return plan.revision }
func (plan CompiledProtocolPlan) ClientDialect() protocolspec.Dialect { return plan.dialect }
func (plan CompiledProtocolPlan) ClientAdapterPolicy() ClientAdapterPolicy {
	return plan.adapterPolicy
}
func (plan CompiledProtocolPlan) Operations() []protocolspec.ClientOperationDefinition {
	return slices.Clone(plan.operations)
}
func (plan CompiledProtocolPlan) DestinationKind() DestinationKind {
	return plan.destinationKind
}
func (plan CompiledProtocolPlan) EgressPolicy() egressnetwork.Policy {
	profile, _ := plan.egressProfile.ExplicitProfile()
	return profile.Policy
}
func (plan CompiledProtocolPlan) EgressProfile() egressprofile.ProfileRevision {
	profile, _ := plan.egressProfile.ExplicitProfile()
	return profile
}
func (plan CompiledProtocolPlan) TransformPipeline() messagetransform.Pipeline {
	return plan.transformPipeline
}
func (plan CompiledProtocolPlan) UpstreamRouteSet() (CompiledRouteSet, bool) {
	if plan.upstreamRouteSet == nil {
		return CompiledRouteSet{}, false
	}
	return cloneCompiledRouteSet(*plan.upstreamRouteSet), true
}

type CompiledEndpointPlan struct {
	id                  ClientEndpointID
	revision            Revision
	origin              originidentity.ClientOrigin
	compatibilityDigest ConnectionCompatibilityDigest
	plans               []CompiledProtocolPlan
}

func (endpoint CompiledEndpointPlan) ID() ClientEndpointID { return endpoint.id }
func (endpoint CompiledEndpointPlan) Revision() Revision   { return endpoint.revision }
func (endpoint CompiledEndpointPlan) ClientOrigin() originidentity.ClientOrigin {
	return endpoint.origin
}
func (endpoint CompiledEndpointPlan) CompatibilityDigest() ConnectionCompatibilityDigest {
	return endpoint.compatibilityDigest
}
func (endpoint CompiledEndpointPlan) ProtocolPlans() []CompiledProtocolPlan {
	result := make([]CompiledProtocolPlan, len(endpoint.plans))
	for index, plan := range endpoint.plans {
		result[index] = cloneCompiledProtocol(plan)
	}
	return result
}

type RequestFacts struct {
	Target             protocolspec.RequestTarget
	DownstreamProtocol wireprofile.ApplicationProtocol
}

type RequestPlan struct {
	environmentDigestText string
	environmentName       string
	resolvedEgress        egressprofile.Resolved
	clientTool            *ClientToolPlan
	environmentID         EnvironmentID
	environmentRevision   Revision
	environmentDigest     CandidateDigest
	contentRecording      ContentRecordingPolicy
	policySet             PolicySet
	endpoint              CompiledEndpointPlan
	protocol              CompiledProtocolPlan
	operation             protocolspec.ClientOperationDefinition
	destinationKind       DestinationKind
	egressProfile         egressprofile.Choice
	transformPipeline     messagetransform.Pipeline
	codecPlan             protocolspec.CodecPlan
	wireProfile           wireprofile.CompiledUpstreamWireProfile
	upstreamRoute         *CompiledRoutePlan
	wireVariant           wireprofile.CompiledUpstreamWireVariant
	originalOrigin        originidentity.ProviderOrigin
}

func (plan RequestPlan) EnvironmentID() EnvironmentID       { return plan.environmentID }
func (plan RequestPlan) EnvironmentRevision() Revision      { return plan.environmentRevision }
func (plan RequestPlan) EnvironmentDigest() CandidateDigest { return plan.environmentDigest }
func (plan RequestPlan) ContentRecording() ContentRecordingPolicy {
	return plan.contentRecording
}
func (plan RequestPlan) PolicySet() PolicySet           { return plan.policySet }
func (plan RequestPlan) Endpoint() CompiledEndpointPlan { return cloneCompiledEndpoint(plan.endpoint) }
func (plan RequestPlan) ProtocolPlan() CompiledProtocolPlan {
	return cloneCompiledProtocol(plan.protocol)
}
func (plan RequestPlan) Operation() protocolspec.ClientOperationDefinition { return plan.operation }
func (plan RequestPlan) PreservesOriginalDestination() bool {
	return plan.destinationKind == DestinationKindOriginal
}
func (plan RequestPlan) UsesUpstreamDestination() bool {
	return plan.destinationKind == DestinationKindUpstream
}
func (plan RequestPlan) EgressPolicy() egressnetwork.Policy { return plan.EgressProfile().Policy }
func (plan RequestPlan) EgressProfile() egressprofile.ProfileRevision {
	profile, _ := plan.egressProfile.ExplicitProfile()
	return profile
}
func (plan RequestPlan) TransformPipeline() messagetransform.Pipeline {
	return plan.transformPipeline
}
func (plan RequestPlan) CodecPlan() protocolspec.CodecPlan { return plan.codecPlan }
func (plan RequestPlan) WireProfile() wireprofile.CompiledUpstreamWireProfile {
	return plan.wireProfile
}
func (plan RequestPlan) UpstreamRoute() (CompiledRoutePlan, bool) {
	if plan.upstreamRoute == nil {
		return CompiledRoutePlan{}, false
	}
	return cloneCompiledRoute(*plan.upstreamRoute), true
}

// WithCurrentManualAccount overlays only the active manual Account from the
// latest published Environment. Route, model, network, Transform, recording,
// and launch authority remain frozen on the Capture's assigned revision.
func (plan RequestPlan) WithCurrentManualAccount(current CompiledRoutePlan) (RequestPlan, error) {
	if plan.upstreamRoute == nil ||
		!plan.upstreamRoute.accountPolicy.IsManual() || !current.accountPolicy.IsManual() ||
		plan.upstreamRoute.id != current.id ||
		plan.upstreamRoute.backend != current.backend ||
		plan.upstreamRoute.target.ID != current.target.ID ||
		plan.upstreamRoute.target.Revision != current.target.Revision ||
		plan.upstreamRoute.target.Origin != current.target.Origin ||
		plan.upstreamRoute.target.RealmID != current.target.RealmID {
		return RequestPlan{}, ErrAccountReadAmbiguous
	}
	route := cloneCompiledRoute(*plan.upstreamRoute)
	previous, next := route.accountPolicy.fixed, current.accountPolicy.fixed
	if previous == nil || next == nil || previous.ID != next.ID || previous.Revision != next.Revision {
		route.allowAccountHistory = false
	} else {
		route.allowAccountHistory = route.allowAccountHistory && current.allowAccountHistory
	}
	route.accountPolicy.mode = current.accountPolicy.mode
	route.accountPolicy.revision = current.accountPolicy.revision
	if current.accountPolicy.mode == AccountSelectionOriginal {
		route.accountPolicy.fixed = nil
		result := plan
		result.upstreamRoute = &route
		return result, nil
	}
	fixed := *current.accountPolicy.fixed
	route.accountPolicy.fixed = &fixed
	replaced := false
	for index := range route.accountPolicy.accounts {
		if route.accountPolicy.accounts[index].ID == fixed.ID {
			route.accountPolicy.accounts[index] = fixed
			replaced = true
			break
		}
	}
	if !replaced {
		route.accountPolicy.accounts = append(route.accountPolicy.accounts, fixed)
	}
	result := plan
	result.upstreamRoute = &route
	return result, nil
}

// AccountReadTarget never runs a Turn selector or guesses from a recent
// Exchange. A control query can precede the first generation entirely.
func (plan RequestPlan) AccountReadTarget() (CompiledRoutePlan, CompiledAccountReference, error) {
	if plan.EnvironmentID() == "" || plan.EnvironmentRevision() == 0 ||
		plan.Operation().Validate() != nil || plan.Operation().Kind() != protocolspec.ClientOperationAccountRead ||
		!plan.UsesUpstreamDestination() {
		return CompiledRoutePlan{}, CompiledAccountReference{}, ErrAccountReadAmbiguous
	}
	set, ok := plan.ProtocolPlan().UpstreamRouteSet()
	if !ok || len(set.CandidateRouteIDs()) != 1 {
		return CompiledRoutePlan{}, CompiledAccountReference{}, ErrAccountReadAmbiguous
	}
	route, ok := plan.UpstreamRoute()
	if !ok {
		return CompiledRoutePlan{}, CompiledAccountReference{}, ErrAccountReadAmbiguous
	}
	account, ok := route.AccountPolicy().FixedAccount()
	if !ok {
		return CompiledRoutePlan{}, CompiledAccountReference{}, ErrAccountReadAmbiguous
	}
	return route, account, nil
}
func (plan RequestPlan) WireVariant() wireprofile.CompiledUpstreamWireVariant {
	return plan.wireVariant
}

// OriginalOperationOrigin returns the frozen inbound authority for catalogued,
// payload-free auxiliary and opaque operations, including beside managed Routes.
// It is separate from OriginalOrigin, which authorizes semantic/account use.
func (plan RequestPlan) OriginalOperationOrigin() (originidentity.ProviderOrigin, bool) {
	if plan.originalOrigin.Validate() != nil || plan.originalOrigin.BasePath() != "" ||
		plan.operation.Validate() != nil || !plan.operation.PayloadClass().AllowsOriginalOrigin() {
		return originidentity.ProviderOrigin{}, false
	}
	switch plan.operation.Kind() {
	case protocolspec.ClientOperationAuxiliary, protocolspec.ClientOperationOpaque:
		return plan.originalOrigin, true
	case protocolspec.ClientOperationAccountRead:
		return plan.OriginalOrigin()
	default:
		return originidentity.ProviderOrigin{}, false
	}
}

func (plan RequestPlan) OriginalOrigin() (originidentity.ProviderOrigin, bool) {
	if (!plan.PreservesOriginalDestination() && !plan.UsesOriginalAccount()) || plan.originalOrigin.Validate() != nil ||
		(plan.UsesOriginalAccount() && plan.originalOrigin != plan.upstreamRoute.target.Origin) {
		return originidentity.ProviderOrigin{}, false
	}
	return plan.originalOrigin, true
}

// UsesOriginalAccount leaves client credentials untouched, without discarding
// the Route's model, recording or network policies.
func (plan RequestPlan) UsesOriginalAccount() bool {
	return plan.upstreamRoute != nil && plan.upstreamRoute.accountPolicy.mode == AccountSelectionOriginal
}

func compileExecution(
	compiler Compiler,
	aggregate Environment,
	kind compilationKind,
) ([]CompiledEndpointPlan, map[string]int, error) {
	if compiler.protocols == nil || compiler.wireProfiles == nil {
		return nil, nil, ErrCompilerUnavailable
	}
	if len(aggregate.PluginBindings) != 0 {
		return nil, nil, ErrUnsupportedPluginBinding
	}
	compiled := make([]CompiledEndpointPlan, 0, len(aggregate.ClientEndpoints))
	byOrigin := make(map[string]int, len(aggregate.ClientEndpoints))
	for _, endpoint := range aggregate.ClientEndpoints {
		compiledEndpoint := CompiledEndpointPlan{
			id: endpoint.ID, revision: endpoint.Revision, origin: endpoint.ClientOrigin,
			plans: make([]CompiledProtocolPlan, 0, len(endpoint.ProtocolPlans)),
		}
		for _, plan := range endpoint.ProtocolPlans {
			if len(plan.PluginBindings) != 0 {
				return nil, nil, ErrUnsupportedPluginBinding
			}
			clientDialect, err := clientDialect(plan.ClientProtocol)
			if err != nil {
				return nil, nil, err
			}
			operations, err := compiler.protocols.OperationsForDialect(clientDialect)
			if err != nil {
				return nil, nil, fmt.Errorf("compile protocol plan %q operations: %w", plan.ID, err)
			}
			transformPolicies := make([]messagetransform.Policy, len(plan.Transforms))
			transformScripts := make([]messagetransform.ScriptRef, len(plan.Transforms))
			for index, transform := range plan.Transforms {
				transformPolicies[index] = transform.Policy
				transformScripts[index] = messagetransform.ScriptRef{
					ID: string(transform.ID), Revision: uint64(transform.Revision), Name: transform.DisplayName,
				}
			}
			transformPipeline, err := messagetransform.CompilePipeline(
				transformPolicies, messagetransform.DefaultLimits(),
			)
			if err == nil {
				transformPipeline, err = transformPipeline.Named(transformScripts)
			}
			if err != nil {
				return nil, nil, fmt.Errorf(
					"compile protocol plan %q message transform: %w",
					plan.ID,
					err,
				)
			}
			compiledPlan := CompiledProtocolPlan{
				id: plan.ID, revision: plan.Revision, dialect: clientDialect,
				adapterPolicy:     plan.ClientAdapterPolicy,
				operations:        operations,
				destinationKind:   plan.Destination.Kind,
				egressProfile:     plan.EgressProfile,
				transformPipeline: transformPipeline,
			}
			switch plan.Destination.Kind {
			case DestinationKindOriginal:
				compiledPlan.originalCodec, err = compiler.protocols.Resolve(
					clientDialect,
					clientDialect,
				)
				if err != nil {
					return nil, nil, fmt.Errorf(
						"compile original Destination %q codec: %w",
						plan.ID,
						err,
					)
				}
				compiledPlan.originalWireProfile, err = compiler.wireProfiles.Resolve(
					wireprofile.FollowClientUpstreamWireProfileRef(),
				)
				if err != nil {
					return nil, nil, fmt.Errorf(
						"compile original Destination %q wire profile: %w",
						plan.ID,
						err,
					)
				}
			case DestinationKindUpstream:
				upstream := plan.Destination.Upstream
				if upstream == nil {
					return nil, nil, ErrInvalidEnvironment
				}
				routeSet := CompiledRouteSet{
					id:         upstream.RouteSet.ID,
					revision:   upstream.RouteSet.Revision,
					defaultID:  upstream.DefaultRouteID,
					candidates: slices.Clone(upstream.RouteSet.CandidateRouteIDs),
					routes:     make(map[UpstreamRouteID]CompiledRoutePlan, len(upstream.Routes)),
				}
				for _, route := range upstream.Routes {
					compiledRoute, err := compileRoute(
						compiler,
						route,
						clientDialect,
						kind,
					)
					if err != nil {
						return nil, nil, err
					}
					routeSet.routes[route.ID] = compiledRoute
				}
				if _, err := routeSet.DefaultRoute(); err != nil {
					return nil, nil, err
				}
				compiledPlan.upstreamRouteSet = &routeSet
			default:
				return nil, nil, ErrInvalidEnvironment
			}
			compiledEndpoint.plans = append(compiledEndpoint.plans, compiledPlan)
		}
		compatibilityDigest, err := compileConnectionCompatibilityDigest(compiledEndpoint)
		if err != nil {
			return nil, nil, err
		}
		compiledEndpoint.compatibilityDigest = compatibilityDigest
		byOrigin[endpoint.ClientOrigin.String()] = len(compiled)
		compiled = append(compiled, compiledEndpoint)
	}
	return compiled, byOrigin, nil
}

// compileConnectionCompatibilityDigest hashes the downstream contract frozen
// into connection evidence. Provider routes, accounts, models, plugins,
// budgets, and egress are excluded because the Capture assignment already
// freezes the complete Environment revision that owns them.
func compileConnectionCompatibilityDigest(endpoint CompiledEndpointPlan) (ConnectionCompatibilityDigest, error) {
	type operationContract struct {
		ID               string                                `json:"id"`
		Revision         protocolspec.Revision                 `json:"revision"`
		Methods          []string                              `json:"methods"`
		PathPattern      string                                `json:"pathPattern"`
		PathMatch        protocolspec.ClientOperationPathMatch `json:"pathMatch"`
		Kind             protocolspec.ClientOperationKind      `json:"kind"`
		Transport        protocolspec.ClientOperationTransport `json:"transport"`
		BodyKind         protocolspec.ClientOperationBodyKind  `json:"bodyKind"`
		MaxBodyBytes     int64                                 `json:"maxBodyBytes"`
		AllowedQueries   []string                              `json:"allowedQueries"`
		AllowedQueryKeys []string                              `json:"allowedQueryKeys"`
	}
	type protocolContract struct {
		Dialect         protocolspec.Dialect `json:"dialect"`
		AdapterID       string               `json:"adapterId"`
		AdapterRevision Revision             `json:"adapterRevision"`
		Operations      []operationContract  `json:"operations"`
	}
	contracts := make([]protocolContract, 0, len(endpoint.plans))
	for _, plan := range endpoint.plans {
		contract := protocolContract{
			Dialect: plan.dialect, AdapterID: plan.adapterPolicy.ID,
			AdapterRevision: plan.adapterPolicy.Revision,
			Operations:      make([]operationContract, 0, len(plan.operations)),
		}
		for _, operation := range plan.operations {
			contract.Operations = append(contract.Operations, operationContract{
				ID: operation.ID().String(), Revision: operation.Revision(),
				Methods: operation.Methods(), PathPattern: operation.PathPattern(),
				PathMatch: operation.PathMatch(), Kind: operation.Kind(),
				Transport: operation.Transport(), BodyKind: operation.BodyKind(),
				MaxBodyBytes: operation.MaxBodyBytes(), AllowedQueries: operation.AllowedQueries(),
				AllowedQueryKeys: operation.AllowedQueryKeys(),
			})
		}
		contracts = append(contracts, contract)
	}
	encoded, err := json.Marshal(contracts)
	if err != nil {
		return ConnectionCompatibilityDigest{}, fmt.Errorf("encode connection compatibility: %w", err)
	}
	return ConnectionCompatibilityDigest(sha256.Sum256(encoded)), nil
}

func compileRoute(
	compiler Compiler,
	route UpstreamRoute,
	client protocolspec.Dialect,
	kind compilationKind,
) (CompiledRoutePlan, error) {
	if len(route.PluginBindings) != 0 {
		return CompiledRoutePlan{}, ErrUnsupportedPluginBinding
	}
	backend, err := backendDialect(route.BackendProtocol)
	if err != nil {
		return CompiledRoutePlan{}, fmt.Errorf("compile route %q: %w", route.ID, err)
	}
	// Checked before the codec pair resolves, so the refusal does not depend
	// on which translating pairs a build registers. Only a candidate (a draft
	// or a publish) is refused: a revision already published keeps restoring,
	// as frozen evidence does, so it cannot stop the runtime from starting.
	// Opted-in single fixed accounts on OpenAI Responses may serve translated
	// clients using honest identity (follow-client or vibermate wire profile),
	// never emulating another product or pooling/rotating accounts.
	allowTranslatedChatGPT := route.AllowTranslatedChatGPT
	if client != backend && route.ProviderTarget.IsChatGPTPlan() {
		err := validateTranslatedChatGPTRoute(compiler, route, backend)
		if kind == compileCandidate && err != nil {
			return CompiledRoutePlan{}, err
		}
		if err == nil {
			allowTranslatedChatGPT = true
		}
	}
	codec, err := compiler.protocols.Resolve(client, backend)
	if err != nil {
		return CompiledRoutePlan{}, fmt.Errorf("compile route %q codec: %w", route.ID, err)
	}
	for _, required := range codec.RequiredCapabilities() {
		if !slices.Contains(route.ProviderTarget.Capabilities, required) {
			return CompiledRoutePlan{}, fmt.Errorf("%w: route %q target lacks %q", ErrInvalidEnvironment, route.ID, required)
		}
	}
	wireRef, err := wireprofile.NewUpstreamWireProfileRef(route.WireProfileRef)
	if err != nil {
		return CompiledRoutePlan{}, fmt.Errorf("compile route %q wire profile: %w", route.ID, err)
	}
	compiledWire, err := compiler.wireProfiles.Resolve(wireRef)
	if err != nil {
		return CompiledRoutePlan{}, fmt.Errorf("compile route %q wire profile: %w", route.ID, err)
	}
	accountPolicy, err := compileAccountPolicy(route)
	if err != nil {
		return CompiledRoutePlan{}, err
	}
	return CompiledRoutePlan{
		id: route.ID, revision: route.Revision,
		target: cloneProviderTarget(route.ProviderTarget), backend: backend,
		codec: codec, accountPolicy: accountPolicy, modelPolicy: cloneModelPolicy(route.ModelPolicy),
		allowAccountHistory:    route.AllowAccountHistory,
		allowTranslatedChatGPT: allowTranslatedChatGPT,
		wireProfile:            compiledWire,
	}, nil
}

// validateTranslatedChatGPTRoute enforces the opt-in and non-impersonation
// guardrails for cross-dialect routes targeting a ChatGPT plan:
//   - only OpenAI Responses backends may opt in;
//   - single fixed account only (no selector, no multi-account rotation);
//   - AllowAccountHistory must be false;
//   - wire profile must be follow-client (preserving the client's real TLS/UA
//     fingerprint) or vibermate (own identity), never emulate_product;
//   - the fixed account must have AllowTranslatedClients opted in and must not
//     set identity headers (User-Agent, Originator, Version, X-Codex-*, etc.).
func validateTranslatedChatGPTRoute(
	compiler Compiler,
	route UpstreamRoute,
	backend protocolspec.Dialect,
) error {
	refuse := func(detail string) error {
		return fmt.Errorf("%w: route %q: %w (%s)", ErrInvalidEnvironment, route.ID, ErrTranslatedChatGPTRoute, detail)
	}
	if backend != protocolspec.DialectOpenAIResponses {
		return refuse("backend protocol is not openai_responses")
	}
	if route.AllowAccountHistory {
		return refuse("allowAccountHistory is forbidden on translated ChatGPT routes")
	}
	if route.AccountPolicy.Mode != AccountSelectionFixed ||
		route.AccountPolicy.Selector != nil ||
		len(route.AccountPolicy.Accounts) != 1 ||
		route.AccountPolicy.FixedAccountID == "" {
		return refuse("requires one fixed account with no selector or rotation")
	}
	wireRef, err := wireprofile.NewUpstreamWireProfileRef(route.WireProfileRef)
	if err != nil {
		return refuse("invalid wire profile")
	}
	compiledWire, err := compiler.wireProfiles.Resolve(wireRef)
	if err != nil {
		return refuse("unknown wire profile")
	}
	if compiledWire.Mode() == wireprofile.UpstreamWireModeEmulateProduct {
		return refuse("product emulation is forbidden on translated ChatGPT routes")
	}
	if compiler.accounts == nil {
		return refuse("account catalog is unavailable")
	}
	account, exists := compiler.accounts.LookupAccount(route.AccountPolicy.FixedAccountID, route.ProviderTarget.ID)
	if !exists || !account.Active || !account.AllowTranslatedClients {
		return refuse("account has not opted into translated clients")
	}
	if account.SetsIdentityHeader {
		return refuse("account header policy sets an identity header")
	}
	return nil
}

// IsChatGPTPlan reports whether a provider target is a ChatGPT plan: the
// built-in ChatGPT realm, any origin on chatgpt.com or one of its subdomains
// (whatever its scheme, port or base path), or an origin the Codex backend
// paths apply to. The compiler refuses a translated route to such a target,
// and the exchange, reading the frozen route's target, refuses one a
// restored revision still holds, with this one predicate.
func (target ProviderTarget) IsChatGPTPlan() bool {
	if target.RealmID == chatGPTRealmID || upstreamendpoint.IsChatGPTCodexOrigin(target.Origin) {
		return true
	}
	host := target.Origin.Host()
	return host == "chatgpt.com" || strings.HasSuffix(host, ".chatgpt.com")
}

func compileAccountPolicy(route UpstreamRoute) (CompiledAccountPolicy, error) {
	policy := route.AccountPolicy
	compiled := CompiledAccountPolicy{revision: policy.Revision, mode: policy.Mode}
	for _, frozen := range policy.Accounts {
		compiled.accounts = append(compiled.accounts, CompiledAccountReference{
			ID: frozen.ID, Revision: frozen.Revision,
			DisplayName:              frozen.DisplayName,
			UpstreamEndpointID:       route.ProviderTarget.ID,
			UpstreamEndpointRevision: route.ProviderTarget.Revision,
			RealmID:                  route.ProviderTarget.RealmID,
		})
	}
	switch policy.Mode {
	case AccountSelectionOriginal:
		// No managed lease or selector is authorized by this mode.
	case AccountSelectionFixed:
		for index := range compiled.accounts {
			if compiled.accounts[index].ID == policy.FixedAccountID {
				fixed := compiled.accounts[index]
				compiled.fixed = &fixed
				break
			}
		}
		if compiled.fixed == nil {
			return CompiledAccountPolicy{}, fmt.Errorf("%w: fixed Account disappeared", ErrInvalidEnvironment)
		}
	case AccountSelectionJavaScript:
		selector := *policy.Selector
		program, err := accountselector.Compile(selector.Policy, accountselector.DefaultLimits())
		if err != nil {
			return CompiledAccountPolicy{}, fmt.Errorf("%w: compile Account Selector: %v", ErrInvalidEnvironment, err)
		}
		compiled.selector = &selector
		compiled.program = program
	default:
		return CompiledAccountPolicy{}, ErrInvalidEnvironment
	}
	return compiled, nil
}

// Candidate admission uses the live catalogs. Execution compilation, including
// recovery, uses only the values frozen in the validated aggregate.
func (compiler Compiler) validateReferences(aggregate Environment) error {
	if err := validateAccounts(aggregate, compiler.accounts); err != nil {
		return err
	}
	if compiler.endpoints != nil {
		for _, endpoint := range aggregate.ClientEndpoints {
			for _, plan := range endpoint.ProtocolPlans {
				for _, route := range destinationRoutes(plan.Destination) {
					if err := validateUpstreamEndpointSnapshot(compiler.endpoints, route); err != nil {
						return err
					}
				}
			}
		}
	}
	return nil
}

func validateUpstreamEndpointSnapshot(
	catalog upstreamendpoint.Catalog,
	route UpstreamRoute,
) error {
	if catalog == nil {
		return fmt.Errorf("%w: managed route %q has no UpstreamEndpoint catalog", ErrInvalidEnvironment, route.ID)
	}
	endpoint, exists := catalog.LookupEndpoint(route.ProviderTarget.ID)
	if exists && endpoint.Revision != uint64(route.ProviderTarget.Revision) {
		return fmt.Errorf("%w: route %q", ErrUpstreamEndpointStale, route.ID)
	}
	if !exists || endpoint.State != upstreamendpoint.StateActive ||
		endpoint.Revision != uint64(route.ProviderTarget.Revision) ||
		endpoint.Origin != route.ProviderTarget.Origin ||
		endpoint.RealmID != route.ProviderTarget.RealmID ||
		!sameCapabilities(endpoint.Capabilities, route.ProviderTarget.Capabilities) ||
		!slices.Contains(endpoint.BackendProtocols, route.BackendProtocol) {
		return fmt.Errorf(
			"%w: route %q does not freeze its declared UpstreamEndpoint",
			ErrInvalidEnvironment,
			route.ID,
		)
	}
	return nil
}

func sameCapabilities(
	left []protocolspec.ProviderCapability,
	right []protocolspec.ProviderCapability,
) bool {
	if len(left) != len(right) {
		return false
	}
	for _, capability := range left {
		if !slices.Contains(right, capability) {
			return false
		}
	}
	return true
}

func clientDialect(protocol ClientProtocol) (protocolspec.Dialect, error) {
	switch protocol {
	case ClientProtocolAnthropicMessages:
		return protocolspec.DialectAnthropicMessages, nil
	case ClientProtocolOpenAIResponses:
		return protocolspec.DialectOpenAIResponses, nil
	case ClientProtocolOpenAIChat:
		return protocolspec.DialectOpenAIChat, nil
	default:
		return "", protocolspec.ErrUnknownDialect
	}
}

func backendDialect(protocol string) (protocolspec.Dialect, error) {
	switch protocol {
	case string(ClientProtocolAnthropicMessages), string(protocolspec.DialectAnthropicMessages):
		return protocolspec.DialectAnthropicMessages, nil
	case string(ClientProtocolOpenAIResponses), string(protocolspec.DialectOpenAIResponses):
		return protocolspec.DialectOpenAIResponses, nil
	case string(ClientProtocolOpenAIChat), string(protocolspec.DialectOpenAIChat):
		return protocolspec.DialectOpenAIChat, nil
	default:
		return "", protocolspec.ErrUnknownDialect
	}
}

func cloneProviderTarget(target ProviderTarget) ProviderTarget {
	cloned := target
	cloned.Capabilities = slices.Clone(target.Capabilities)
	return cloned
}

func cloneCompiledAccountPolicy(policy CompiledAccountPolicy) CompiledAccountPolicy {
	cloned := policy
	cloned.accounts = slices.Clone(policy.accounts)
	if policy.fixed != nil {
		fixed := *policy.fixed
		cloned.fixed = &fixed
	}
	if policy.selector != nil {
		selector := *policy.selector
		cloned.selector = &selector
	}
	return cloned
}

func cloneCompiledRoute(route CompiledRoutePlan) CompiledRoutePlan {
	cloned := route
	cloned.target = cloneProviderTarget(route.target)
	cloned.accountPolicy = cloneCompiledAccountPolicy(route.accountPolicy)
	cloned.modelPolicy = cloneModelPolicy(route.modelPolicy)
	return cloned
}

func cloneCompiledRouteSet(set CompiledRouteSet) CompiledRouteSet {
	cloned := set
	cloned.candidates = slices.Clone(set.candidates)
	cloned.routes = make(map[UpstreamRouteID]CompiledRoutePlan, len(set.routes))
	for id, route := range set.routes {
		cloned.routes[id] = cloneCompiledRoute(route)
	}
	return cloned
}

func cloneCompiledProtocol(plan CompiledProtocolPlan) CompiledProtocolPlan {
	cloned := plan
	cloned.operations = slices.Clone(plan.operations)
	if plan.upstreamRouteSet != nil {
		routeSet := cloneCompiledRouteSet(*plan.upstreamRouteSet)
		cloned.upstreamRouteSet = &routeSet
	}
	return cloned
}

func cloneCompiledEndpoint(endpoint CompiledEndpointPlan) CompiledEndpointPlan {
	cloned := endpoint
	cloned.plans = make([]CompiledProtocolPlan, len(endpoint.plans))
	for index, plan := range endpoint.plans {
		cloned.plans[index] = cloneCompiledProtocol(plan)
	}
	return cloned
}

func (plan RequestPlan) EnvironmentName() string { return plan.environmentName }

// ObservationReferences borrows scalar facts from the admitted immutable plan;
// obtaining attribution must not clone executable route/transform collections.
func (plan RequestPlan) ObservationReferences() (ClientEndpointID, Revision, ClientProtocolPlanID, Revision, UpstreamRouteID, Revision) {
	var route UpstreamRouteID
	var revision Revision
	if plan.upstreamRoute != nil {
		route, revision = plan.upstreamRoute.id, plan.upstreamRoute.revision
	}
	return plan.endpoint.ID(), plan.endpoint.Revision(), plan.protocol.ID(), plan.protocol.Revision(), route, revision
}

func (plan RequestPlan) EnvironmentDigestText() string { return plan.environmentDigestText }
