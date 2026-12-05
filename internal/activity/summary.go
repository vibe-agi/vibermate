package activity

import (
	"context"
	"github.com/vibe-agi/vibermate/internal/captureidentity"
	"time"
)

// SummaryScope selects one launch (optionally narrowed to one conversation) or
// one proven native client session. A session may span launches; its client is
// part of its identity, not a label.
type SummaryScope struct {
	CaptureRunID    string `json:"captureRunId,omitempty"`
	ManualCaptureID string `json:"manualCaptureId,omitempty"`
	ConversationID  string `json:"conversationId,omitempty"`
	Client          string `json:"client,omitempty"`
	SessionID       string `json:"sessionId,omitempty"`
}

func (scope SummaryScope) Validate() error {
	launch := scope.CaptureRunID != "" || scope.ManualCaptureID != ""
	session := scope.Client != "" || scope.SessionID != ""
	if launch == session || (PageRequest{
		Limit: 1, CaptureRunID: scope.CaptureRunID, ManualCaptureID: scope.ManualCaptureID,
		ConversationProjectionID: scope.ConversationID,
	}).Validate() != nil {
		return ErrInvalidEvent
	}
	if session && scope.ConversationID != "" {
		return ErrInvalidEvent
	}
	if session && (validateIdentity("client", scope.Client, false) != nil ||
		validateIdentity("session", scope.SessionID, false) != nil) {
		return ErrInvalidEvent
	}
	return nil
}

// CaptureActivitySummary carries compact per-session request outcome counts
// for the Sessions list so rows can surface attention without per-row reads.
// Failed excludes requests blocked on purpose by a script.
type CaptureActivitySummary struct {
	Requests         int `json:"requests"`
	Changed          int `json:"changed"`
	Blocked          int `json:"blocked"`
	Failed           int `json:"failed"`
	ApprovalsWaiting int `json:"approvalsWaiting,omitempty"`
}

type FailureCount struct {
	ReasonCode string `json:"reasonCode"`
	Count      int    `json:"count"`
}

// CaptureObservationSummary describes retained authorization observations,
// separately from the request lifecycle counts and their timestamp extrema.
type CaptureObservationSummary struct {
	CaptureKind        captureidentity.Kind `json:"captureKind"`
	CaptureID          string               `json:"captureId"`
	ArchiveEpoch       uint64               `json:"archiveEpoch"`
	CaptureGeneration  uint64               `json:"captureGeneration"`
	CredentialRevision uint64               `json:"credentialRevision"`
	FirstObservedAt    *time.Time           `json:"firstObservedAt"`
	LastObservedAt     *time.Time           `json:"lastObservedAt"`
}

// ExchangeSummary counts the lifecycle winner once across all retained
// requests in Scope, never just a loaded page. It does not claim that a start
// without a retained terminal is still executing in the upstream provider.
type ExchangeSummary struct {
	InspectionExpiresAt time.Time                  `json:"-"`
	CaptureObservation  *CaptureObservationSummary `json:"captureObservation,omitempty"`
	Scope               SummaryScope               `json:"scope"`
	GeneratedAt         time.Time                  `json:"generatedAt"`
	Requests            int                        `json:"requests"`
	Succeeded           int                        `json:"succeeded"`
	Failed              int                        `json:"failed"`
	Blocked             int                        `json:"blocked,omitempty"`
	Changed             int                        `json:"changed,omitempty"`
	Canceled            int                        `json:"canceled"`
	Pending             int                        `json:"pending"`
	FirstObservedAt     *time.Time                 `json:"firstObservedAt"`
	LastObservedAt      *time.Time                 `json:"lastObservedAt"`
	Failures            []FailureCount             `json:"failures"`
	OtherFailures       int                        `json:"otherFailures"`
	// ContentBodiesAvailable is set only for launch scopes. It answers whether
	// any non-expired full conversation body remains for that Capture, so a
	// statistics view can skip conversations(200) identity enrichment.
	ContentBodiesAvailable *bool `json:"contentBodiesAvailable,omitempty"`
}

func (manager *Manager) SummarizeExchanges(ctx context.Context, scope SummaryScope) (ExchangeSummary, error) {
	if manager == nil || scope.Validate() != nil {
		return ExchangeSummary{}, ErrInvalidEvent
	}
	operation, finish, err := manager.begin(ctx)
	if err != nil {
		return ExchangeSummary{}, err
	}
	defer finish()
	result, err := manager.repository.SummarizeExchanges(operation, scope)
	if err == nil {
		result.GeneratedAt = manager.clock.Now().UTC()
	}
	return result, err
}

type captureSummaryRepository interface {
	SummarizeCaptures(context.Context, []captureidentity.Reference) (map[captureidentity.Reference]CaptureActivitySummary, error)
}

func (manager *Manager) SummarizeCaptures(
	ctx context.Context,
	refs []captureidentity.Reference,
) (map[captureidentity.Reference]CaptureActivitySummary, error) {
	if manager == nil {
		return nil, ErrInvalidEvent
	}
	reader, ok := manager.repository.(captureSummaryRepository)
	if !ok {
		return map[captureidentity.Reference]CaptureActivitySummary{}, nil
	}
	operation, finish, err := manager.begin(ctx)
	if err != nil {
		return nil, err
	}
	defer finish()
	return reader.SummarizeCaptures(operation, refs)
}
