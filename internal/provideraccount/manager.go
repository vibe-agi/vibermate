package provideraccount

import (
	"context"
	"errors"
	"fmt"
	"math"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/vibe-agi/vibermate/internal/egressprofile"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/exchange"
	"github.com/vibe-agi/vibermate/internal/originidentity"
	"github.com/vibe-agi/vibermate/internal/providerauth"
	"github.com/vibe-agi/vibermate/internal/secretstore"
	"github.com/vibe-agi/vibermate/internal/upstreamendpoint"
)

type Clock interface {
	Now() time.Time
}

type systemClock struct{}

func (systemClock) Now() time.Time { return time.Now().UTC() }

type Manager struct {
	mu sync.RWMutex

	repository     Repository
	secrets        secretstore.Store
	endpoints      upstreamendpoint.Catalog
	realms         map[string]Realm
	accounts       map[ID]Account
	clock          Clock
	deletion       environment.AccountDeletionGuard
	preparer       CredentialPreparer
	egressProfiles egressprofile.Controller
	egressDefaults egressprofile.Resolver
	active         map[ID]uint64
	operations     map[ID]accountOperation
	refreshing     map[ID]chan struct{}
	epochs         map[ID]secretstore.Revision
	inFlight       uint64
	drained        chan struct{}
	closing        bool
	closed         chan struct{}
}

type accountOperation uint8

const (
	accountOperationCreate accountOperation = iota + 1
	accountOperationReplaceSecret
	accountOperationDelete
	accountOperationAssociation
	accountOperationRefresh
	accountOperationNote
	accountOperationSettings
)

var (
	_ Controller                     = (*Manager)(nil)
	_ environment.AccountCatalog     = (*Manager)(nil)
	_ exchange.AccountLeaseAuthority = (*Manager)(nil)
)

func BuiltInRealms() []Realm {
	return []Realm{
		{
			ID: "anthropic.official",
			BackendProtocols: []string{
				string(environment.ClientProtocolAnthropicMessages),
			},
			Drivers: []providerauth.DriverRef{
				providerauth.AnthropicAPIKeyDriverRef(),
				providerauth.StaticHeaderDriverRef(),
			},
		},
		{
			ID: "openai.platform",
			BackendProtocols: []string{
				string(environment.ClientProtocolOpenAIResponses),
				string(environment.ClientProtocolOpenAIChat),
			},
			Drivers: []providerauth.DriverRef{
				providerauth.StaticHeaderDriverRef(),
			},
		},
		{
			ID: "openai.chatgpt",
			BackendProtocols: []string{
				string(environment.ClientProtocolOpenAIResponses),
			},
			Drivers: []providerauth.DriverRef{
				providerauth.StaticHeaderDriverRef(),
				providerauth.CodexOAuthDriverRef(),
			},
		},
	}
}

// BindCredentialPreparer completes runtime composition for rotating drivers.
// Static credentials never invoke it.
func (manager *Manager) BindCredentialPreparer(preparer CredentialPreparer) error {
	if manager == nil || preparer == nil {
		return ErrPreparationUnavailable
	}
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.closing || manager.preparer != nil {
		return ErrPreparationUnavailable
	}
	manager.preparer = preparer
	return nil
}

func NewManager(
	ctx context.Context,
	repository Repository,
	secrets secretstore.Store,
	endpoints upstreamendpoint.Catalog,
	realms []Realm,
	clock Clock,
) (*Manager, error) {
	if ctx == nil || repository == nil || secrets == nil || endpoints == nil {
		return nil, errors.New("ProviderAccount manager dependencies are incomplete")
	}
	if clock == nil {
		clock = systemClock{}
	}
	compiledRealms := make(map[string]Realm, len(realms))
	for _, realm := range realms {
		if err := realm.Validate(); err != nil {
			return nil, fmt.Errorf("compile ProviderAuthRealm: %w", err)
		}
		if _, duplicate := compiledRealms[realm.ID]; duplicate {
			return nil, ErrInvalidAccount
		}
		realm.BackendProtocols = slices.Clone(realm.BackendProtocols)
		realm.Drivers = slices.Clone(realm.Drivers)
		compiledRealms[realm.ID] = realm
	}
	if len(compiledRealms) == 0 {
		return nil, errors.New("ProviderAccount manager has no authentication realms")
	}
	loaded, err := repository.LoadAll(ctx)
	if err != nil {
		return nil, fmt.Errorf("recover ProviderAccounts: %w", err)
	}
	accounts := make(map[ID]Account, len(loaded))
	for _, account := range loaded {
		if err := validateForEndpoint(account, endpoints, compiledRealms); err != nil {
			return nil, fmt.Errorf("recover ProviderAccount %q: %w", account.ID, err)
		}
		if _, duplicate := accounts[account.ID]; duplicate {
			return nil, ErrInvalidAccount
		}
		accounts[account.ID] = account
	}
	return &Manager{
		repository: repository, secrets: secrets, endpoints: endpoints, realms: compiledRealms,
		accounts: accounts, clock: clock,
		active:     make(map[ID]uint64),
		operations: make(map[ID]accountOperation),
		refreshing: make(map[ID]chan struct{}),
		epochs:     make(map[ID]secretstore.Revision),
		closed:     make(chan struct{}),
	}, nil
}

// BindDeletionGuard completes the one-time runtime composition cycle after
// the Environment manager has been built with this Manager as its account
// catalog. ProductRuntime calls it before exposing either authority.
func (manager *Manager) BindDeletionGuard(guard environment.AccountDeletionGuard) error {
	if manager == nil || guard == nil {
		return ErrDeletionUnavailable
	}
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.closing || manager.deletion != nil {
		return ErrDeletionUnavailable
	}
	manager.deletion = guard
	return nil
}

func (manager *Manager) LookupAccount(value string, endpointID string) (environment.AccountDescriptor, bool) {
	if manager == nil {
		return environment.AccountDescriptor{}, false
	}
	id, err := NewID(value)
	if err != nil {
		return environment.AccountDescriptor{}, false
	}
	manager.mu.RLock()
	if manager.closing {
		manager.mu.RUnlock()
		return environment.AccountDescriptor{}, false
	}
	account, exists := manager.accounts[id]
	if !exists {
		manager.mu.RUnlock()
		return environment.AccountDescriptor{}, false
	}
	endpoint, exists := manager.endpoints.LookupEndpoint(endpointID)
	if !exists || !account.Associations.Contains(endpoint.ID) || !account.CompatibleEndpoint(endpoint) {
		manager.mu.RUnlock()
		return environment.AccountDescriptor{}, false
	}
	realm, exists := realmForEndpoint(endpoint, manager.realms)
	if !exists {
		manager.mu.RUnlock()
		return environment.AccountDescriptor{}, false
	}
	manager.mu.RUnlock()
	descriptor := account.Descriptor(realm, endpoint)
	if account.AllowTranslatedClients && account.Driver == providerauth.StaticHeaderDriverRef() {
		descriptor.SetsIdentityHeader = manager.accountSetsIdentityHeader(account)
	}
	return descriptor, true
}

func (manager *Manager) accountSetsIdentityHeader(account Account) bool {
	if manager.secrets == nil {
		return false
	}
	metadata, err := manager.secrets.Inspect(context.Background(), account.SecretRef)
	if err != nil || metadata.State != secretstore.StateConfigured {
		return false
	}
	setNames, _, err := manager.readCredentialPolicySummary(
		context.Background(),
		account.SecretRef,
		metadata.Revision,
		account.Driver,
	)
	if err != nil {
		return true
	}
	for _, name := range setNames {
		if isIdentityHeaderName(name) {
			return true
		}
	}
	return false
}

func isIdentityHeaderName(name string) bool {
	lower := strings.ToLower(strings.TrimSpace(name))
	switch lower {
	case "user-agent", "originator", "version", "session-id", "x-client-request-id":
		return true
	}
	return strings.HasPrefix(lower, "x-codex-") || strings.HasPrefix(lower, "x-openai-")
}

func (manager *Manager) List(ctx context.Context) ([]View, error) {
	if ctx == nil || manager == nil {
		return nil, ErrInvalidAccount
	}
	manager.mu.RLock()
	if manager.closing {
		manager.mu.RUnlock()
		return nil, ErrManagerClosing
	}
	accounts := make([]Account, 0, len(manager.accounts))
	for _, account := range manager.accounts {
		accounts = append(accounts, account)
	}
	manager.mu.RUnlock()
	sort.Slice(accounts, func(left, right int) bool {
		return accounts[left].ID.String() < accounts[right].ID.String()
	})
	views := make([]View, 0, len(accounts))
	for _, account := range accounts {
		view, err := manager.view(ctx, account)
		if err != nil {
			return nil, err
		}
		views = append(views, view)
	}
	return views, nil
}

func (manager *Manager) Get(ctx context.Context, id ID) (View, error) {
	account, err := manager.account(id)
	if err != nil {
		return View{}, err
	}
	return manager.view(ctx, account)
}

func (manager *Manager) Create(ctx context.Context, command CreateCommand) (View, error) {
	if ctx == nil || command.Secret == nil {
		return View{}, ErrInvalidAccount
	}
	setHeaderNames, deleteHeaderNames, err := credentialPolicySummary(
		command.Secret,
		command.Driver,
	)
	if err != nil {
		return View{}, ErrInvalidAccount
	}
	reference, err := secretReference(command.ID)
	if err != nil {
		return View{}, err
	}
	now := manager.clock.Now().UTC()
	endpoint, exists := manager.endpoints.LookupEndpoint(command.UpstreamEndpointID.String())
	if !exists || endpoint.State != upstreamendpoint.StateActive {
		return View{}, upstreamendpoint.ErrEndpointNotFound
	}
	account := Account{
		ID: command.ID, DisplayName: command.DisplayName,
		Origin: endpoint.Origin, RealmID: endpoint.RealmID, AssociationRevision: 1,
		Driver: command.Driver, SecretRef: reference, State: StateActive,
		Revision: 1, CreatedAt: now, UpdatedAt: now,
		SettingsRevision: 1, AutomaticRefresh: command.AutomaticRefresh,
	}
	if !account.CompatibleEndpoint(endpoint) {
		return View{}, ErrEndpointMismatch
	}
	realm, validRealm := realmForEndpoint(endpoint, manager.realms)
	if !validRealm || !slices.Contains(realm.Drivers, account.Driver) {
		return View{}, ErrRealmMismatch
	}
	if !command.Unlinked {
		account.Associations, err = NewEndpointAssociations([]upstreamendpoint.ID{endpoint.ID})
		if err != nil {
			return View{}, err
		}
	}
	if err := validateForEndpoint(account, manager.endpoints, manager.realms); err != nil {
		return View{}, err
	}
	manager.mu.Lock()
	if manager.closing {
		manager.mu.Unlock()
		return View{}, ErrManagerClosing
	}
	if _, exists := manager.operations[command.ID]; exists {
		manager.mu.Unlock()
		return View{}, ErrOperationInProgress
	}
	if _, exists := manager.accounts[command.ID]; exists {
		manager.mu.Unlock()
		return View{}, ErrRevisionConflict
	}
	manager.operations[command.ID] = accountOperationCreate
	manager.beginInFlightLocked()
	manager.mu.Unlock()

	repositoryCommitted := false
	credentialEpoch := secretstore.Revision(0)
	defer func() {
		manager.mu.Lock()
		if repositoryCommitted {
			// The account row is the durable identity authority. If credential
			// storage failed after that commit, publish the account as missing so
			// the operator can repair it with ReplaceSecret.
			manager.accounts[account.ID] = account
			if credentialEpoch != 0 {
				manager.epochs[account.ID] = credentialEpoch
			}
		}
		if manager.operations[account.ID] == accountOperationCreate {
			delete(manager.operations, account.ID)
		}
		manager.finishInFlightLocked()
		manager.mu.Unlock()
	}()

	result, err := manager.repository.Write(ctx, 0, account)
	if err != nil && result.Outcome != CommitCommitted {
		return View{}, err
	}
	if result.Outcome != CommitCommitted || result.Account != account {
		if result.Outcome == CommitConflict {
			return View{}, ErrRevisionConflict
		}
		return View{}, errors.New("ProviderAccount create did not commit")
	}
	repositoryCommitted = true
	metadata, err := manager.secrets.Replace(ctx, secretstore.ReplaceCommand{
		Reference: reference, ExpectedRevision: 0, Value: command.Secret,
	})
	if err != nil {
		return View{}, fmt.Errorf("store ProviderAccount credential: %w", err)
	}
	if metadata.Validate() != nil || metadata.State != secretstore.StateConfigured || metadata.Revision == 0 {
		return View{}, errors.New("SecretStore returned invalid ProviderAccount metadata")
	}
	credentialEpoch = metadata.Revision
	return View{
		Account: account,
		Health: Health{
			State: HealthReady, CredentialEpoch: uint64(metadata.Revision),
		},
		SetHeaderNames:    setHeaderNames,
		DeleteHeaderNames: deleteHeaderNames,
	}, nil
}

func (manager *Manager) ReplaceSecret(
	ctx context.Context,
	command ReplaceSecretCommand,
) (View, error) {
	if ctx == nil || command.Secret == nil || command.ExpectedCredentialEpoch > MaxRevision {
		return View{}, ErrInvalidAccount
	}
	if condition := command.Precondition; condition != nil &&
		(condition.CreatedAt.IsZero() || condition.SecretRef.String() == "" || command.ExpectedCredentialEpoch == 0) {
		return View{}, ErrInvalidAccount
	}
	manager.mu.Lock()
	if manager.closing {
		manager.mu.Unlock()
		return View{}, ErrManagerClosing
	}
	if _, exists := manager.operations[command.ID]; exists {
		manager.mu.Unlock()
		return View{}, ErrOperationInProgress
	}
	account, exists := manager.accounts[command.ID]
	if !exists {
		manager.mu.Unlock()
		return View{}, ErrAccountNotFound
	}
	if condition := command.Precondition; condition != nil &&
		(!account.CreatedAt.Equal(condition.CreatedAt) || account.SecretRef != condition.SecretRef) {
		manager.mu.Unlock()
		return View{}, ErrRevisionConflict
	}
	manager.operations[command.ID] = accountOperationReplaceSecret
	manager.beginInFlightLocked()
	manager.mu.Unlock()
	defer manager.finishOperation(command.ID, accountOperationReplaceSecret)

	setHeaderNames, deleteHeaderNames, err := credentialPolicySummary(
		command.Secret,
		account.Driver,
	)
	if err != nil {
		return View{}, ErrInvalidAccount
	}

	metadata, err := manager.secrets.Replace(ctx, secretstore.ReplaceCommand{
		Reference:        account.SecretRef,
		ExpectedRevision: secretstore.Revision(command.ExpectedCredentialEpoch),
		Value:            command.Secret,
	})
	if err != nil {
		if errors.Is(err, secretstore.ErrRevisionConflict) {
			return View{}, ErrRevisionConflict
		}
		return View{}, fmt.Errorf("replace ProviderAccount credential: %w", err)
	}
	if metadata.Validate() != nil || metadata.State != secretstore.StateConfigured || metadata.Revision == 0 {
		return View{}, errors.New("SecretStore returned invalid ProviderAccount metadata")
	}
	manager.mu.Lock()
	manager.epochs[account.ID] = metadata.Revision
	preparer := manager.preparer
	manager.mu.Unlock()
	if preparer != nil {
		preparer.Forget(account.SecretRef, metadata.Revision)
	}
	return View{
		Account: account,
		Health: Health{
			State: HealthReady, CredentialEpoch: uint64(metadata.Revision),
		},
		SetHeaderNames:    setHeaderNames,
		DeleteHeaderNames: deleteHeaderNames,
	}, nil
}

func (manager *Manager) Delete(
	ctx context.Context,
	command DeleteCommand,
) (DeleteResult, error) {
	if ctx == nil || command.ExpectedCredentialEpoch > MaxRevision {
		return DeleteResult{}, ErrInvalidAccount
	}
	id, err := NewID(command.ID.String())
	if err != nil {
		return DeleteResult{}, ErrInvalidAccount
	}
	command.ID = id
	manager.mu.RLock()
	if manager.closing {
		manager.mu.RUnlock()
		return DeleteResult{}, ErrManagerClosing
	}
	guard := manager.deletion
	manager.mu.RUnlock()
	if guard == nil {
		return DeleteResult{}, ErrDeletionUnavailable
	}
	references, err := guard.GuardAccountDeletion(
		ctx,
		command.ID.String(),
		func() error { return manager.deleteUnreferenced(ctx, command) },
	)
	if err != nil {
		return DeleteResult{}, err
	}
	if len(references) != 0 {
		return DeleteResult{References: references}, nil
	}
	return DeleteResult{Deleted: true, References: []environment.AccountReference{}}, nil
}

func (manager *Manager) deleteUnreferenced(
	ctx context.Context,
	command DeleteCommand,
) error {
	manager.mu.Lock()
	if manager.closing {
		manager.mu.Unlock()
		return ErrManagerClosing
	}
	if _, exists := manager.operations[command.ID]; exists {
		manager.mu.Unlock()
		return ErrOperationInProgress
	}
	account, exists := manager.accounts[command.ID]
	if !exists {
		manager.mu.Unlock()
		return ErrAccountNotFound
	}
	if manager.active[command.ID] != 0 {
		manager.mu.Unlock()
		return ErrAccountInUse
	}
	manager.operations[command.ID] = accountOperationDelete
	manager.beginInFlightLocked()
	manager.mu.Unlock()

	committed := false
	defer func() {
		manager.mu.Lock()
		if committed {
			delete(manager.accounts, account.ID)
			delete(manager.active, account.ID)
			delete(manager.epochs, account.ID)
		}
		if manager.operations[account.ID] == accountOperationDelete {
			delete(manager.operations, account.ID)
		}
		manager.finishInFlightLocked()
		manager.mu.Unlock()
	}()

	metadata, inspectErr := manager.secrets.Inspect(ctx, account.SecretRef)
	if inspectErr != nil && !errors.Is(inspectErr, secretstore.ErrNotFound) {
		return fmt.Errorf("inspect ProviderAccount credential before deletion: %w", inspectErr)
	}
	if inspectErr == nil {
		if metadata.Validate() != nil {
			return errors.New("SecretStore returned invalid ProviderAccount metadata")
		}
		switch metadata.State {
		case secretstore.StateConfigured:
			if uint64(metadata.Revision) != command.ExpectedCredentialEpoch {
				return ErrRevisionConflict
			}
			if err := manager.secrets.Delete(ctx, account.SecretRef); err != nil &&
				!errors.Is(err, secretstore.ErrNotFound) {
				return fmt.Errorf("delete ProviderAccount credential: %w", err)
			}
		case secretstore.StateMissing:
			// A previous attempt may have removed the secret before the
			// durable metadata commit failed. The retry can safely finish
			// removing the account record with the caller's last observed
			// credential epoch.
		case secretstore.StateUnavailable:
			return secretstore.ErrUnavailable
		}
	}
	manager.mu.RLock()
	preparer := manager.preparer
	manager.mu.RUnlock()
	if preparer != nil {
		// Deletion supersedes every epoch of this credential.
		preparer.Forget(account.SecretRef, math.MaxUint64)
	}
	result, err := manager.repository.Delete(ctx, account.ID, account.Revision)
	if err != nil && result.Outcome != CommitCommitted {
		if result.Outcome == CommitConflict {
			return ErrRevisionConflict
		}
		return err
	}
	if result.Outcome != CommitCommitted {
		if result.Outcome == CommitConflict {
			return ErrRevisionConflict
		}
		return errors.New("ProviderAccount deletion did not commit")
	}
	committed = true
	return nil
}

func (manager *Manager) Acquire(
	ctx context.Context,
	request exchange.AccountLeaseRequest,
) (providerauth.Lease, error) {
	if ctx == nil || request.AccountRevision() == 0 || request.RealmID() == "" ||
		request.UpstreamEndpointID() == "" || request.UpstreamEndpointRevision() == 0 ||
		request.UpstreamEndpointOrigin().Validate() != nil || request.EgressChoice().Validate() != nil {
		return nil, ErrInvalidAccount
	}
	id, err := NewID(request.AccountID())
	if err != nil {
		return nil, err
	}
	return manager.acquire(ctx, accountLeaseScope{
		id:                       id,
		accountRevision:          uint64(request.AccountRevision()),
		realmID:                  request.RealmID(),
		upstreamEndpointID:       request.UpstreamEndpointID(),
		upstreamEndpointRevision: uint64(request.UpstreamEndpointRevision()),
		upstreamEndpointOrigin:   request.UpstreamEndpointOrigin(),
		egressProfile:            request.EgressChoice(),
	})
}

// AcquireEndpointCredential leases one explicit ProviderAccount for an
// Endpoint-owned runtime operation such as model discovery. It deliberately
// does not accept an Exchange-shaped request: model discovery has no frozen
// Turn authority, but it must still prove the same Account -> Endpoint
// ownership and freeze the credential revision used for the request.
func (manager *Manager) AcquireEndpointCredential(
	ctx context.Context,
	id ID,
	endpoint upstreamendpoint.Endpoint,
) (providerauth.Lease, error) {
	if ctx == nil || manager == nil || endpoint.Validate() != nil ||
		endpoint.State != upstreamendpoint.StateActive {
		return nil, ErrInvalidAccount
	}
	if _, err := NewID(id.String()); err != nil {
		return nil, err
	}
	manager.mu.RLock()
	if manager.closing {
		manager.mu.RUnlock()
		return nil, ErrManagerClosing
	}
	account, exists := manager.accounts[id]
	manager.mu.RUnlock()
	if !exists {
		return nil, ErrAccountNotFound
	}
	if !account.Associations.Contains(endpoint.ID) || !account.CompatibleEndpoint(endpoint) {
		return nil, ErrEndpointMismatch
	}
	return manager.acquire(ctx, accountLeaseScope{
		egressProfile:            egressprofile.Inherit(),
		id:                       account.ID,
		accountRevision:          account.Revision,
		realmID:                  endpoint.RealmID,
		upstreamEndpointID:       endpoint.ID.String(),
		upstreamEndpointRevision: endpoint.Revision,
		upstreamEndpointOrigin:   endpoint.Origin,
	})
}

type accountLeaseScope struct {
	egressProfile            egressprofile.Choice
	ownerOperation           bool
	id                       ID
	accountRevision          uint64
	realmID                  string
	upstreamEndpointID       string
	upstreamEndpointRevision uint64
	upstreamEndpointOrigin   originidentity.ProviderOrigin
}

func (manager *Manager) acquire(
	ctx context.Context,
	scope accountLeaseScope,
) (providerauth.Lease, error) {
	for {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		manager.mu.Lock()
		if manager.closing {
			manager.mu.Unlock()
			return nil, ErrManagerClosing
		}
		done := manager.refreshing[scope.id]
		if done == nil {
			break // Keep the lock through account validation and epoch freezing.
		}
		manager.mu.Unlock()
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-manager.closed:
			return nil, ErrManagerClosing
		case <-done:
		}
	}
	// Annotation writes do not change the credential or routing authority. New
	// requests can keep acquiring it while the note is being persisted.
	if operation, exists := manager.operations[scope.id]; exists && operation != accountOperationNote && operation != accountOperationSettings {
		manager.mu.Unlock()
		return nil, ErrOperationInProgress
	}
	account, exists := manager.accounts[scope.id]
	if !exists {
		manager.mu.Unlock()
		return nil, ErrAccountNotFound
	}
	if account.State != StateActive {
		manager.mu.Unlock()
		return nil, ErrAccountDisabled
	}
	if !scope.ownerOperation && !account.Associations.Contains(upstreamendpoint.ID(scope.upstreamEndpointID)) {
		manager.mu.Unlock()
		return nil, ErrEndpointMismatch
	}
	if account.Revision != scope.accountRevision {
		manager.mu.Unlock()
		return nil, ErrRealmMismatch
	}
	if scope.ownerOperation && (account.Origin != scope.upstreamEndpointOrigin || account.RealmID != scope.realmID) {
		manager.mu.Unlock()
		return nil, ErrRealmMismatch
	}
	credentialEpoch := manager.epochs[scope.id]
	manager.active[scope.id]++
	manager.beginInFlightLocked()
	manager.mu.Unlock()
	releaseOnError := true
	defer func() {
		if releaseOnError {
			manager.release(scope.id)
		}
		manager.finishInFlight()
	}()

	endpoint, endpointExists := manager.endpoints.LookupEndpoint(
		scope.upstreamEndpointID,
	)
	// A published route keeps its original profile revision when the runtime
	// adds an authentication capability. Never retarget it: the live endpoint
	// must still authorize this account at the exact frozen origin and realm.
	// Future revisions, revoked links, disabled endpoints and removed drivers
	// remain closed; account identity and credential epoch stay independently
	// revision-bound above and below this check.
	if !scope.ownerOperation && (!endpointExists || endpoint.State != upstreamendpoint.StateActive ||
		endpoint.Revision < scope.upstreamEndpointRevision || endpoint.RealmID != scope.realmID ||
		endpoint.Origin != scope.upstreamEndpointOrigin || !account.CompatibleEndpoint(endpoint)) {
		return nil, ErrEndpointMismatch
	}
	resolved, err := manager.resolveTargetEgress(ctx, account, scope.egressProfile, scope.upstreamEndpointOrigin)
	if err != nil {
		return nil, err
	}
	if credentialEpoch == 0 {
		metadata, err := manager.secrets.Inspect(ctx, account.SecretRef)
		if err != nil {
			return nil, fmt.Errorf("inspect ProviderAccount credential: %w", err)
		}
		if metadata.Validate() != nil || metadata.State != secretstore.StateConfigured || metadata.Revision == 0 {
			return nil, ErrCredentialMissing
		}
		credentialEpoch = metadata.Revision
		manager.observeCredentialEpoch(account.ID, credentialEpoch)
	}
	credentialScope := account.credentialScope(scope.realmID, uint64(credentialEpoch), resolved)
	if credentialScope.Validate() != nil {
		return nil, ErrInvalidAccount
	}
	manager.mu.RLock()
	preparer := manager.preparer
	manager.mu.RUnlock()
	if account.AutomaticRefresh && preparer == nil {
		return nil, ErrPreparationUnavailable
	}
	if account.SupportsAutomaticRefresh() && preparer != nil {
		prepared, err := preparer.Prepare(
			ctx, account.Driver, account.SecretRef, credentialScope, account.AutomaticRefresh,
		)
		if err != nil {
			return nil, fmt.Errorf("prepare ProviderAccount credential: %w", err)
		}
		if prepared < credentialEpoch || prepared > secretstore.MaxRevision {
			return nil, ErrCredentialMissing
		}
		credentialEpoch = prepared
		credentialScope.CredentialEpoch = uint64(prepared)
		manager.observeCredentialEpoch(account.ID, credentialEpoch)
	}
	releaseOnError = false
	return &lease{
		account: credentialScope,
		driver:  account.Driver,
		secret:  account.SecretRef,
		release: func() { manager.release(scope.id) },
	}, nil
}

func (manager *Manager) finishOperation(id ID, operation accountOperation) {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.operations[id] == operation {
		delete(manager.operations, id)
		if operation == accountOperationRefresh {
			close(manager.refreshing[id])
			delete(manager.refreshing, id)
		}
	}
	manager.finishInFlightLocked()
}

func (manager *Manager) observeCredentialEpoch(id ID, epoch secretstore.Revision) {
	if epoch == 0 {
		return
	}
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if _, exists := manager.accounts[id]; !exists {
		return
	}
	if current := manager.epochs[id]; current == 0 || epoch > current {
		manager.epochs[id] = epoch
	}
}

func (manager *Manager) beginInFlightLocked() {
	if manager.inFlight == 0 {
		manager.drained = make(chan struct{})
	}
	manager.inFlight++
}

func (manager *Manager) finishInFlight() {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	manager.finishInFlightLocked()
}

func (manager *Manager) finishInFlightLocked() {
	if manager.inFlight == 0 {
		return
	}
	manager.inFlight--
	if manager.inFlight == 0 {
		close(manager.drained)
	}
}

func (manager *Manager) release(id ID) {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.active[id] <= 1 {
		delete(manager.active, id)
		return
	}
	manager.active[id]--
}

// Shutdown closes account admission. It does not close the injected
// SecretStore because that physical store is owned by the Host.
func (manager *Manager) Shutdown(ctx context.Context) error {
	if manager == nil {
		return nil
	}
	if ctx == nil {
		return errors.New("ProviderAccount shutdown context is nil")
	}
	manager.mu.Lock()
	if !manager.closing {
		manager.closing = true
		close(manager.closed)
	}
	if manager.inFlight == 0 {
		manager.mu.Unlock()
		return nil
	}
	drained := manager.drained
	manager.mu.Unlock()
	select {
	case <-drained:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

func (manager *Manager) account(id ID) (Account, error) {
	if _, err := NewID(id.String()); err != nil || manager == nil {
		return Account{}, ErrInvalidAccount
	}
	manager.mu.RLock()
	defer manager.mu.RUnlock()
	if manager.closing {
		return Account{}, ErrManagerClosing
	}
	account, exists := manager.accounts[id]
	if !exists {
		return Account{}, ErrAccountNotFound
	}
	return account, nil
}

func (manager *Manager) view(ctx context.Context, account Account) (View, error) {
	if ctx == nil {
		return View{}, ErrInvalidAccount
	}
	if account.State == StateDisabled {
		return View{Account: account, Health: Health{State: HealthDisabled}}, nil
	}
	metadata, err := manager.secrets.Inspect(ctx, account.SecretRef)
	if err != nil {
		if errors.Is(err, secretstore.ErrNotFound) {
			return View{Account: account, Health: Health{State: HealthMissing}}, nil
		}
		return View{Account: account, Health: Health{State: HealthUnavailable}}, nil
	}
	if metadata.Validate() != nil {
		return View{}, errors.New("SecretStore returned invalid ProviderAccount metadata")
	}
	switch metadata.State {
	case secretstore.StateConfigured:
		manager.observeCredentialEpoch(account.ID, metadata.Revision)
		setHeaderNames, deleteHeaderNames, summaryErr := manager.readCredentialPolicySummary(
			ctx,
			account.SecretRef,
			metadata.Revision,
			account.Driver,
		)
		if summaryErr != nil {
			return View{Account: account, Health: Health{
				State: HealthUnavailable, CredentialEpoch: uint64(metadata.Revision),
			}}, nil
		}
		return View{
			Account: account,
			Health: Health{
				State: HealthReady, CredentialEpoch: uint64(metadata.Revision),
			},
			SetHeaderNames:    setHeaderNames,
			DeleteHeaderNames: deleteHeaderNames,
		}, nil
	case secretstore.StateMissing:
		return View{Account: account, Health: Health{State: HealthMissing}}, nil
	case secretstore.StateUnavailable:
		return View{Account: account, Health: Health{
			State: HealthUnavailable, CredentialEpoch: uint64(metadata.Revision),
		}}, nil
	default:
		return View{}, errors.New("SecretStore returned unsupported ProviderAccount metadata")
	}
}

func credentialPolicySummary(
	value *secretstore.Value,
	driver providerauth.DriverRef,
) ([]string, []string, error) {
	if value == nil {
		return nil, nil, ErrInvalidAccount
	}
	encoded, err := value.CopyBytes()
	if err != nil {
		return nil, nil, err
	}
	defer clear(encoded)
	material, err := providerauth.ParseMaterial(encoded)
	if err != nil {
		return nil, nil, err
	}
	defer material.Destroy()
	policy := material.HeaderPolicy()
	if err := policy.ValidateForDriver(driver); err != nil {
		return nil, nil, err
	}
	setHeaderNames := policy.SensitiveHeaderNames()
	deleteHeaderNames := slices.Clone(policy.Delete)
	return setHeaderNames, deleteHeaderNames, nil
}

func (manager *Manager) readCredentialPolicySummary(
	ctx context.Context,
	reference secretstore.Reference,
	revision secretstore.Revision,
	driver providerauth.DriverRef,
) ([]string, []string, error) {
	value, err := manager.secrets.ReadAtRevision(ctx, reference, revision)
	value, err = secretstore.ValidateReaderResult(value, err)
	if err != nil {
		return nil, nil, err
	}
	defer value.Destroy()
	return credentialPolicySummary(value, driver)
}

func validateForEndpoint(
	account Account,
	endpoints upstreamendpoint.Catalog,
	realms map[string]Realm,
) error {
	if err := account.Validate(); err != nil {
		return err
	}
	for _, id := range account.Associations.IDs() {
		endpoint, exists := endpoints.LookupEndpoint(id.String())
		if !exists || !account.CompatibleEndpoint(endpoint) {
			return ErrInvalidAccount
		}
		realm, exists := realmForEndpoint(endpoint, realms)
		if !exists || !slices.Contains(realm.Drivers, account.Driver) || !sameStrings(realm.BackendProtocols, endpoint.BackendProtocols) {
			return ErrInvalidAccount
		}
	}
	return nil
}

// realmForEndpoint keeps official realms closed while allowing one explicitly
// configured Endpoint to own its own authentication realm. The Endpoint ID is
// the custom realm identity, so no host, protocol, model, or credential shape
// is used to infer authority.
func realmForEndpoint(endpoint upstreamendpoint.Endpoint, realms map[string]Realm) (Realm, bool) {
	if realm, exists := realms[endpoint.RealmID]; exists {
		return realm, true
	}
	if endpoint.RealmID != endpoint.ID.String() {
		return Realm{}, false
	}
	realm := Realm{
		ID:               endpoint.RealmID,
		BackendProtocols: slices.Clone(endpoint.BackendProtocols),
		Drivers:          slices.Clone(endpoint.Drivers),
	}
	if realm.Validate() != nil {
		return Realm{}, false
	}
	return realm, true
}

func sameStrings(left, right []string) bool {
	if len(left) != len(right) {
		return false
	}
	for _, value := range left {
		if !slices.Contains(right, value) {
			return false
		}
	}
	return true
}

type lease struct {
	account providerauth.AccountRef
	driver  providerauth.DriverRef
	secret  secretstore.Reference
	release func()
	once    sync.Once
}

func (*lease) Mode() providerauth.CredentialMode             { return providerauth.CredentialManaged }
func (item *lease) Driver() providerauth.DriverRef           { return item.driver }
func (item *lease) Secret() secretstore.Reference            { return item.secret }
func (item *lease) Account() (providerauth.AccountRef, bool) { return item.account, true }
func (item *lease) Release() {
	item.once.Do(func() {
		if item.release != nil {
			item.release()
		}
	})
}
