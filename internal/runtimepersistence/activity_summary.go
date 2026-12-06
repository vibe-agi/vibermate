package runtimepersistence

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"time"

	"github.com/vibe-agi/vibermate/internal/activity"
	"github.com/vibe-agi/vibermate/internal/captureidentity"
)

func classifyScriptSummaryRow(reasonCode string, encoded []byte) (blocked, changed bool, err error) {
	if reasonCode == "message_transform_blocked" {
		blocked = true
	}
	if len(encoded) == 0 {
		return blocked, false, nil
	}
	outcomes, err := decodeScriptOutcomes(encoded)
	if err != nil {
		return false, false, err
	}
	for _, outcome := range outcomes {
		if outcome.Outcome == activity.ScriptBlocked {
			blocked = true
		}
		if outcome.Outcome == activity.ScriptChanged || outcome.Changed > 0 {
			changed = true
		}
	}
	return blocked, changed, nil
}

func (repository *activityRepository) SummarizeExchanges(ctx context.Context, scope activity.SummaryScope) (activity.ExchangeSummary, error) {
	if scope.Validate() != nil {
		return activity.ExchangeSummary{}, activity.ErrInvalidEvent
	}
	operation, finish, err := repository.operations.begin(ctx)
	if err != nil {
		return activity.ExchangeSummary{}, err
	}
	defer finish()
	pageScope := activity.PageRequest{
		CaptureRunID:             scope.CaptureRunID,
		ManualCaptureID:          scope.ManualCaptureID,
		ConversationProjectionID: scope.ConversationID,
	}
	candidates, args := exchangeSummaryCandidateQuery(pageScope)
	if scope.SessionID != "" {
		// The existing (client_kind, session_id, exchange_id) index bounds the
		// session before lifecycle grouping. Do not scan local Agent logs here.
		candidates += ` AND subject_id IN (
			SELECT exchange_id FROM runtime_exchange_agent_identities
			WHERE client_kind=? AND session_id=?)`
		args = append(args, scope.Client, scope.SessionID)
	}
	rows, err := repository.reads.QueryContext(operation, `SELECT status,
		CASE WHEN status='failed' THEN reason_code ELSE '' END AS failure_code,
		count(*),min(occurred_at_unix_ms),max(occurred_at_unix_ms)
		FROM (`+candidates+`) GROUP BY status,failure_code`, args...)
	if err != nil {
		return activity.ExchangeSummary{}, err
	}
	defer rows.Close()
	result := activity.ExchangeSummary{Scope: scope, Failures: []activity.FailureCount{}}
	for rows.Next() {
		var status activity.Status
		var reason string
		var count int
		var first, last int64
		if err := rows.Scan(&status, &reason, &count, &first, &last); err != nil {
			return activity.ExchangeSummary{}, err
		}
		result.Requests += count
		switch status {
		case activity.StatusSucceeded:
			result.Succeeded += count
		case activity.StatusFailed:
			result.Failed += count
			result.Failures = append(result.Failures, activity.FailureCount{ReasonCode: reason, Count: count})
		case activity.StatusCanceled:
			result.Canceled += count
		case activity.StatusPending:
			result.Pending += count
		default:
			return activity.ExchangeSummary{}, fmt.Errorf("invalid exchange summary status: %s", status)
		}
		firstAt, lastAt := fromUnixMillis(first), fromUnixMillis(last)
		if result.FirstObservedAt == nil || firstAt.Before(*result.FirstObservedAt) {
			result.FirstObservedAt = &firstAt
		}
		if result.LastObservedAt == nil || lastAt.After(*result.LastObservedAt) {
			result.LastObservedAt = &lastAt
		}
	}
	if err := rows.Err(); err != nil {
		return activity.ExchangeSummary{}, err
	}
	scriptCol := "NULL AS script_outcomes"
	if repository.scripts {
		scriptCol = "script_outcomes_json AS script_outcomes"
	}
	scriptCandidates, scriptArgs := exchangeCandidateQuerySelecting(pageScope,
		`subject_id, reason_code, kind, `+scriptCol)
	if scope.SessionID != "" {
		scriptCandidates += ` AND subject_id IN (
			SELECT exchange_id FROM runtime_exchange_agent_identities
			WHERE client_kind=? AND session_id=?)`
		scriptArgs = append(scriptArgs, scope.Client, scope.SessionID)
	}
	scriptRows, err := repository.reads.QueryContext(operation,
		`SELECT reason_code, script_outcomes FROM (`+scriptCandidates+`)
		 WHERE reason_code = 'message_transform_blocked' OR script_outcomes IS NOT NULL`,
		scriptArgs...)
	if err != nil {
		return activity.ExchangeSummary{}, err
	}
	defer scriptRows.Close()
	for scriptRows.Next() {
		var reason string
		var encoded []byte
		if err := scriptRows.Scan(&reason, &encoded); err != nil {
			return activity.ExchangeSummary{}, err
		}
		blocked, changed, err := classifyScriptSummaryRow(reason, encoded)
		if err != nil {
			return activity.ExchangeSummary{}, err
		}
		if blocked {
			result.Blocked++
		}
		if changed {
			result.Changed++
		}
	}
	if err := scriptRows.Err(); err != nil {
		return activity.ExchangeSummary{}, err
	}
	sort.Slice(result.Failures, func(i, j int) bool {
		left, right := result.Failures[i], result.Failures[j]
		if left.Count != right.Count {
			return left.Count > right.Count
		}
		return left.ReasonCode < right.ReasonCode
	})
	if len(result.Failures) > 10 {
		for _, failure := range result.Failures[10:] {
			result.OtherFailures += failure.Count
		}
		result.Failures = result.Failures[:10]
	}
	if scope.CaptureRunID != "" || scope.ManualCaptureID != "" {
		available, err := repository.launchContentBodiesAvailable(operation, scope)
		if err != nil {
			return activity.ExchangeSummary{}, err
		}
		result.ContentBodiesAvailable = &available
	}
	return result, nil
}

func (repository *activityRepository) SummarizeCaptures(
	ctx context.Context,
	refs []captureidentity.Reference,
) (map[captureidentity.Reference]activity.CaptureActivitySummary, error) {
	summaries := make(map[captureidentity.Reference]activity.CaptureActivitySummary, len(refs))
	if len(refs) == 0 {
		return summaries, nil
	}
	operation, finish, err := repository.operations.begin(ctx)
	if err != nil {
		return nil, err
	}
	defer finish()
	var runIDs, manualIDs []string
	for _, ref := range refs {
		if ref.Validate() != nil {
			continue
		}
		if ref.Kind == captureidentity.KindManagedRun {
			runIDs = append(runIDs, ref.ID)
		} else if ref.Kind == captureidentity.KindManualCapture {
			manualIDs = append(manualIDs, ref.ID)
		}
	}
	if len(runIDs) == 0 && len(manualIDs) == 0 {
		return summaries, nil
	}
	scriptCol := "NULL AS script_outcomes"
	if repository.scripts {
		scriptCol = "candidate.script_outcomes_json AS script_outcomes"
	}
	var clauses []string
	var args []any
	if len(runIDs) > 0 {
		clauses = append(clauses, "candidate.capture_run_id IN ("+sqlPlaceholders(len(runIDs))+")")
		for _, id := range runIDs {
			args = append(args, id)
		}
	}
	if len(manualIDs) > 0 {
		clauses = append(clauses, "candidate.manual_capture_id IN ("+sqlPlaceholders(len(manualIDs))+")")
		for _, id := range manualIDs {
			args = append(args, id)
		}
	}
	query := `SELECT candidate.capture_run_id, candidate.manual_capture_id,
		candidate.status, candidate.reason_code, ` + scriptCol + `
		FROM runtime_activities AS candidate
		WHERE candidate.kind IN ('exchange.started', 'exchange.completed')
		  AND (` + strings.Join(clauses, " OR ") + `)
		  AND NOT EXISTS (
			SELECT 1 FROM runtime_activities AS winner
			WHERE winner.kind IN ('exchange.started', 'exchange.completed')
			  AND winner.subject_id = candidate.subject_id
			  AND (
				(winner.kind = 'exchange.completed' AND candidate.kind <> 'exchange.completed')
				OR (winner.kind = candidate.kind AND winner.sequence > candidate.sequence)
			  )
		  )`
	rows, err := repository.reads.QueryContext(operation, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var runID, manualID, reason string
		var status activity.Status
		var encoded []byte
		if err := rows.Scan(&runID, &manualID, &status, &reason, &encoded); err != nil {
			return nil, err
		}
		var ref captureidentity.Reference
		if runID != "" {
			ref = captureidentity.Reference{Kind: captureidentity.KindManagedRun, ID: runID}
		} else if manualID != "" {
			ref = captureidentity.Reference{Kind: captureidentity.KindManualCapture, ID: manualID}
		} else {
			continue
		}
		blocked, changed, err := classifyScriptSummaryRow(reason, encoded)
		if err != nil {
			return nil, err
		}
		entry := summaries[ref]
		entry.Requests++
		if blocked {
			entry.Blocked++
		} else if status == activity.StatusFailed {
			entry.Failed++
		}
		if changed {
			entry.Changed++
		}
		summaries[ref] = entry
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return summaries, nil
}

func sqlPlaceholders(count int) string {
	if count <= 0 {
		return ""
	}
	return strings.Repeat("?,", count-1) + "?"
}

// launchContentBodiesAvailable is one EXISTS against the content scope index.
// Statistics use it instead of listing conversations and probing each Latest.
func (repository *activityRepository) launchContentBodiesAvailable(
	ctx context.Context,
	scope activity.SummaryScope,
) (bool, error) {
	kind, id := "managed_run", scope.CaptureRunID
	if scope.ManualCaptureID != "" {
		kind, id = "manual_capture", scope.ManualCaptureID
	}
	var available int
	err := repository.reads.QueryRowContext(
		ctx,
		`SELECT EXISTS (
			SELECT 1 FROM runtime_exchange_contents
			WHERE scope_kind = ? AND scope_id = ?
			  AND mode = 'full' AND expires_at_unix_ms > ?
		)`,
		kind,
		id,
		time.Now().UTC().UnixMilli(),
	).Scan(&available)
	if err != nil {
		return false, err
	}
	return available == 1, nil
}
