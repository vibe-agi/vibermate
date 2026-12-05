// Package provideraccount owns global upstream account configuration and
// attempt-scoped credential leases. Secret bytes remain in SecretStore.
package provideraccount

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/vibe-agi/vibermate/internal/cyberaccess"
	"github.com/vibe-agi/vibermate/internal/egressprofile"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/originidentity"
	"github.com/vibe-agi/vibermate/internal/providerauth"
	"github.com/vibe-agi/vibermate/internal/secretstore"
	"github.com/vibe-agi/vibermate/internal/upstreamendpoint"
)

const (
	MaxIdentityBytes    = 128
	MaxDisplayNameBytes = 256
	MaxNoteCharacters   = 256
	MaxRevision         = uint64(1<<63 - 1)
)

var (
	ErrInvalidAccount         = errors.New("ProviderAccount is invalid")
	ErrAccountNotFound        = errors.New("ProviderAccount was not found")
	ErrRevisionConflict       = errors.New("ProviderAccount revision conflicts with the expected revision")
	ErrAccountDisabled        = errors.New("ProviderAccount is disabled")
	ErrEndpointMismatch       = errors.New("ProviderAccount is not authorized for the requested UpstreamEndpoint")
	ErrRealmMismatch          = errors.New("ProviderAccount does not belong to the requested realm")
	ErrCredentialMissing      = errors.New("ProviderAccount credential is unavailable")
	ErrAccountInUse           = errors.New("ProviderAccount is referenced by a published Environment")
	ErrOperationInProgress    = errors.New("ProviderAccount has another operation in progress")
	ErrDeletionUnavailable    = errors.New("ProviderAccount deletion authority is unavailable")
	ErrPreparationUnavailable = errors.New("ProviderAccount credential preparation authority is unavailable")
	ErrManagerClosing         = errors.New("ProviderAccount manager is closing")
	ErrSettingsUnavailable    = errors.New("ProviderAccount settings authority is unavailable")
)

type ID string

func NewID(value string) (ID, error) {
	if !validIdentity(value) {
		return "", ErrInvalidAccount
	}
	return ID(value), nil
}

func (id ID) String() string { return string(id) }

type State string

const (
	StateActive   State = "active"
	StateDisabled State = "disabled"
)

func (state State) Valid() bool {
	return state == StateActive || state == StateDisabled
}

type Realm struct {
	ID               string
	BackendProtocols []string
	Drivers          []providerauth.DriverRef
}

func (realm Realm) Validate() error {
	if !validIdentity(realm.ID) || len(realm.BackendProtocols) == 0 || len(realm.Drivers) == 0 {
		return ErrInvalidAccount
	}
	protocols := make(map[string]struct{}, len(realm.BackendProtocols))
	for _, protocol := range realm.BackendProtocols {
		if !validIdentity(protocol) {
			return ErrInvalidAccount
		}
		if _, duplicate := protocols[protocol]; duplicate {
			return ErrInvalidAccount
		}
		protocols[protocol] = struct{}{}
	}
	drivers := make(map[string]struct{}, len(realm.Drivers))
	for _, driver := range realm.Drivers {
		if _, err := providerauth.NewDriverRef(driver.String()); err != nil {
			return ErrInvalidAccount
		}
		if _, duplicate := drivers[driver.String()]; duplicate {
			return ErrInvalidAccount
		}
		drivers[driver.String()] = struct{}{}
	}
	return nil
}

type Account struct {
	ID                  ID
	DisplayName         string
	Note                string
	NoteRevision        uint64
	Origin              originidentity.ProviderOrigin
	Associations        EndpointAssociations
	AssociationRevision uint64
	RealmID             string
	Driver              providerauth.DriverRef
	SecretRef           secretstore.Reference
	State               State
	Revision            uint64
	// Settings are frozen when a lease is acquired, independently of the
	// identity revision embedded in published routes. A zero profile inherits.
	SettingsRevision       uint64
	EgressProfile          egressprofile.ProfileRevision
	AutomaticRefresh       bool
	CyberAccessProgram     cyberaccess.Preference
	AllowTranslatedClients bool
	CreatedAt              time.Time
	UpdatedAt              time.Time
}

func (account Account) Validate() error {
	parsedID, err := NewID(account.ID.String())
	if err != nil || parsedID != account.ID ||
		account.Origin.Validate() != nil || account.AssociationRevision == 0 || account.AssociationRevision > MaxRevision ||
		!validDisplayName(account.DisplayName) ||
		!ValidNote(account.Note) || account.NoteRevision > MaxRevision || (account.Note != "" && account.NoteRevision == 0) ||
		!validIdentity(account.RealmID) ||
		!account.State.Valid() ||
		account.Revision == 0 || account.Revision > MaxRevision ||
		account.SettingsRevision == 0 || account.SettingsRevision > MaxRevision ||
		(account.EgressProfile != (egressprofile.ProfileRevision{}) && account.EgressProfile.Validate() != nil) ||
		(account.AutomaticRefresh && !account.SupportsAutomaticRefresh()) ||
		!account.CyberAccessProgram.Valid() ||
		(account.CyberAccessProgram != cyberaccess.Standard && !account.SupportsCyberAccessPrograms()) ||
		(account.AllowTranslatedClients && !account.SupportsTranslatedClients()) ||
		account.SecretRef.String() == "" ||
		account.CreatedAt.IsZero() || account.UpdatedAt.IsZero() ||
		account.UpdatedAt.Before(account.CreatedAt) {
		return ErrInvalidAccount
	}
	parsedDriver, err := providerauth.NewDriverRef(account.Driver.String())
	if err != nil || parsedDriver != account.Driver {
		return ErrInvalidAccount
	}
	parsedSecret, err := secretstore.ParseReference(account.SecretRef.String())
	if err != nil || parsedSecret != account.SecretRef {
		return ErrInvalidAccount
	}
	return nil
}

func (account Account) SupportsAutomaticRefresh() bool {
	return account.Driver == providerauth.CodexOAuthDriverRef()
}

// SupportsCyberAccessPrograms identifies the account scope for cyber program selection.
// It does not establish the account's entitlement for any request model.
func (account Account) SupportsCyberAccessPrograms() bool {
	return upstreamendpoint.SupportsCodexCatalog(account.Origin, account.Driver)
}

// SupportsTranslatedClients reports whether this account belongs to a ChatGPT
// plan that can opt into serving translated clients (e.g. Claude Code).
func (account Account) SupportsTranslatedClients() bool {
	return account.RealmID == "openai.chatgpt" || upstreamendpoint.IsChatGPTCodexOrigin(account.Origin)
}

func (account Account) CompatibleEndpoint(endpoint upstreamendpoint.Endpoint) bool {
	return account.Origin == endpoint.Origin && slices.Contains(endpoint.Drivers, account.Driver)
}

func (account Account) Descriptor(
	realm Realm,
	endpoint upstreamendpoint.Endpoint,
) environment.AccountDescriptor {
	return environment.AccountDescriptor{
		ID: account.ID.String(), Revision: environment.Revision(account.Revision),
		DisplayName:              account.DisplayName,
		UpstreamEndpointID:       endpoint.ID.String(),
		UpstreamEndpointRevision: environment.Revision(endpoint.Revision),
		RealmID:                  endpoint.RealmID, Active: account.State == StateActive && endpoint.State == upstreamendpoint.StateActive,
		BackendProtocols:       append([]string(nil), realm.BackendProtocols...),
		Driver:                 account.Driver.String(),
		AllowTranslatedClients: account.AllowTranslatedClients,
	}
}

type HealthState string

const (
	HealthReady       HealthState = "ready"
	HealthDisabled    HealthState = "disabled"
	HealthMissing     HealthState = "credential_missing"
	HealthUnavailable HealthState = "credential_unavailable"
)

type Health struct {
	State           HealthState
	CredentialEpoch uint64
}

func (health Health) Validate() error {
	switch health.State {
	case HealthReady:
		if health.CredentialEpoch == 0 || health.CredentialEpoch > MaxRevision {
			return ErrInvalidAccount
		}
	case HealthDisabled, HealthMissing:
		if health.CredentialEpoch != 0 {
			return ErrInvalidAccount
		}
	case HealthUnavailable:
		if health.CredentialEpoch > MaxRevision {
			return ErrInvalidAccount
		}
	default:
		return ErrInvalidAccount
	}
	return nil
}

type View struct {
	Account           Account
	Health            Health
	SetHeaderNames    []string
	DeleteHeaderNames []string
}

type CommitOutcome string

const (
	CommitCommitted     CommitOutcome = "committed"
	CommitConflict      CommitOutcome = "conflict"
	CommitNotCommitted  CommitOutcome = "not_committed"
	CommitIndeterminate CommitOutcome = "indeterminate"
)

type CommitResult struct {
	Outcome CommitOutcome
	Account Account
	Actual  uint64
}

type Repository interface {
	LoadAll(context.Context) ([]Account, error)
	Load(context.Context, ID) (Account, bool, error)
	Write(context.Context, uint64, Account) (CommitResult, error)
	WriteAssociations(context.Context, uint64, Account) (CommitResult, error)
	WriteNote(context.Context, uint64, Account) (CommitResult, error)
	WriteSettings(context.Context, uint64, Account) (CommitResult, error)
	Delete(context.Context, ID, uint64) (CommitResult, error)
}

type CreateCommand struct {
	ID          ID
	DisplayName string
	// UpstreamEndpointID selects the credential's origin and authentication
	// realm at creation. It is not an owner retained by the stored Account.
	UpstreamEndpointID upstreamendpoint.ID
	// Unlinked imports a credential scope without authorizing any profile.
	Unlinked bool
	Driver   providerauth.DriverRef
	Secret   *secretstore.Value
	// Imports default off. Only an explicit managed OAuth login opts in.
	AutomaticRefresh bool
}

type ReplaceSecretCommand struct {
	ID                      ID
	ExpectedCredentialEpoch uint64
	Secret                  *secretstore.Value
	Precondition            *ReplacementPrecondition
}

// ReplacementPrecondition binds a delayed credential replacement to an
// account incarnation. Nil preserves the ordinary epoch-only replacement.
type ReplacementPrecondition struct {
	CreatedAt time.Time
	SecretRef secretstore.Reference
}

type DeleteCommand struct {
	ID                      ID
	ExpectedCredentialEpoch uint64
}

type DeleteResult struct {
	Deleted    bool
	References []environment.AccountReference
}

type Controller interface {
	List(context.Context) ([]View, error)
	Get(context.Context, ID) (View, error)
	Create(context.Context, CreateCommand) (View, error)
	SetAssociation(context.Context, AssociationCommand) (View, error)
	SetNote(context.Context, NoteCommand) (View, error)
	SetSettings(context.Context, SettingsCommand) (View, error)
	ReplaceSecret(context.Context, ReplaceSecretCommand) (View, error)
	RefreshCredential(context.Context, ID, uint64) (View, error)
	Delete(context.Context, DeleteCommand) (DeleteResult, error)
	AcquireEndpointCredential(
		context.Context,
		ID,
		upstreamendpoint.Endpoint,
	) (providerauth.Lease, error)
}

// CredentialPreparer completes pending credential storage before a lease freezes
// its epoch. The boolean permits new automatic rotations, not storage recovery.
// Implementations own provider-specific I/O; ProviderAccount owns the lease.
type CredentialPreparer interface {
	Prepare(
		context.Context,
		providerauth.DriverRef,
		secretstore.Reference,
		providerauth.AccountRef,
		bool,
	) (secretstore.Revision, error)
	// Forget releases retained rotations after an owner replaces or deletes the
	// credential. In-flight writes must still obey SecretStore compare-and-swap.
	Forget(reference secretstore.Reference, supersededBelow secretstore.Revision)
}

// CredentialRefresher is the explicit user-initiated rotation capability of a
// dynamic credential preparer. Secret material never crosses this interface.
type CredentialRefresher interface {
	Refresh(context.Context, providerauth.DriverRef, secretstore.Reference, providerauth.AccountRef) (secretstore.Revision, error)
}

func secretReference(id ID) (secretstore.Reference, error) {
	return secretstore.ParseReference("secret://provider-account/" + id.String())
}

func validIdentity(value string) bool {
	if value == "" || len(value) > MaxIdentityBytes || !utf8.ValidString(value) || strings.TrimSpace(value) != value {
		return false
	}
	for _, character := range value {
		if unicode.IsControl(character) || character > unicode.MaxASCII ||
			!(character >= 'a' && character <= 'z') &&
				!(character >= 'A' && character <= 'Z') &&
				!(character >= '0' && character <= '9') &&
				character != '-' && character != '_' && character != '.' && character != ':' {
			return false
		}
	}
	return true
}

func validDisplayName(value string) bool {
	if value == "" || len(value) > MaxDisplayNameBytes || !utf8.ValidString(value) || strings.TrimSpace(value) != value {
		return false
	}
	for _, character := range value {
		if unicode.IsControl(character) {
			return false
		}
	}
	return true
}
