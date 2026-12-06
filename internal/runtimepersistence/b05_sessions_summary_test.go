package runtimepersistence

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/activity"
	"github.com/vibe-agi/vibermate/internal/agentconversation"
	"github.com/vibe-agi/vibermate/internal/captureidentity"
)

func TestB05ActivitySummaryCountsBlocksChangesConversationsAndSearch(t *testing.T) {
	store := openTestStore(t, filepath.Join(t.TempDir(), "b05-summary.db"))
	defer shutdownTestStore(t, store)
	repository := store.ActivityRepository()
	ctx := context.Background()
	now := time.Date(2026, 12, 5, 12, 0, 0, 0, time.UTC)

	appendDone := func(id, runID, convID string, status activity.Status, reason string, scripts []activity.ScriptOutcome) {
		t.Helper()
		record := activity.Record{
			ID:                id + "-end",
			SubjectID:         id,
			OccurredAt:        now,
			Kind:              activity.KindExchangeCompleted,
			Status:            status,
			ReasonCode:        reason,
			CaptureRunID:      runID,
			ConnectionID:      "conn-" + id,
			SourceKind:        activity.SourceCaptureRun,
			SourceDisplayName: "Claude Code",
			SourceRecognition: activity.SourceRecognitionVerified,
			Scripts:           scripts,
		}
		setFrozenExecutionEvidence(&record, "work")
		record.AccountID, record.AccountRevision, record.CredentialEpoch = "", 0, 0
		record.Conversation = &agentconversation.Ref{
			ProjectionID: convID,
			DisplayName:  convID,
			Kind:         agentconversation.KindMain,
			Evidence:     agentconversation.EvidenceCaptureRun,
		}
		if _, err := repository.Append(ctx, record); err != nil {
			t.Fatal(err)
		}
		now = now.Add(time.Second)
	}

	// Main conversation: 1 succeeded, 1 blocked by script, 1 upstream failure.
	appendDone("ex-1", "run-a", "conv-main", activity.StatusSucceeded, "", nil)
	appendDone("ex-2", "run-a", "conv-main", activity.StatusFailed, "message_transform_blocked", nil)
	appendDone("ex-3", "run-a", "conv-main", activity.StatusFailed, "provider_transport_failed", nil)
	// Subagent conversation: 1 succeeded.
	appendDone("ex-4", "run-a", "conv-sub", activity.StatusSucceeded, "", nil)
	// Separate run: 1 succeeded.
	appendDone("ex-5", "run-b", "conv-other", activity.StatusSucceeded, "", nil)

	whole, err := repository.SummarizeExchanges(ctx, activity.SummaryScope{CaptureRunID: "run-a"})
	if err != nil {
		t.Fatal(err)
	}
	if whole.Requests != 4 || whole.Succeeded != 2 || whole.Failed != 2 || whole.Blocked != 1 {
		t.Fatalf("whole summary = %+v, want requests=4 succeeded=2 failed=2 blocked=1", whole)
	}

	sub, err := repository.SummarizeExchanges(ctx, activity.SummaryScope{
		CaptureRunID:   "run-a",
		ConversationID: "conv-sub",
	})
	if err != nil {
		t.Fatal(err)
	}
	if sub.Requests != 1 || sub.Succeeded != 1 || sub.Failed != 0 || sub.Blocked != 0 {
		t.Fatalf("conversation summary = %+v, want requests=1 succeeded=1 failed=0 blocked=0", sub)
	}

	type captureSummarizer interface {
		SummarizeCaptures(context.Context, []captureidentity.Reference) (map[captureidentity.Reference]activity.CaptureActivitySummary, error)
	}
	refA := captureidentity.Reference{Kind: captureidentity.KindManagedRun, ID: "run-a"}
	refB := captureidentity.Reference{Kind: captureidentity.KindManagedRun, ID: "run-b"}
	batch, err := repository.(captureSummarizer).SummarizeCaptures(ctx, []captureidentity.Reference{refA, refB})
	if err != nil {
		t.Fatal(err)
	}
	if got := batch[refA]; got.Requests != 4 || got.Blocked != 1 || got.Failed != 1 {
		t.Fatalf("batch[run-a] = %+v, want requests=4 blocked=1 failed=1 (excluding block)", got)
	}
	if got := batch[refB]; got.Requests != 1 || got.Blocked != 0 || got.Failed != 0 {
		t.Fatalf("batch[run-b] = %+v, want requests=1 blocked=0 failed=0", got)
	}

	// Searching for message_transform_failed must also find message_transform_blocked.
	searchPage, err := repository.SearchExchanges(ctx, activity.SearchRequest{
		Query: activity.SearchQuery{
			Limit:  20,
			Reason: "message_transform_failed",
		},
		ContentAvailableAt: now,
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(searchPage.Items) != 1 || searchPage.Items[0].Record.SubjectID != "ex-2" {
		t.Fatalf("search for message_transform_failed got %d items, want ex-2", len(searchPage.Items))
	}
}
