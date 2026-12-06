package runtimepersistence

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"sort"
	"strings"
	"time"

	"github.com/vibe-agi/vibermate/internal/protocolcore"
	"github.com/vibe-agi/vibermate/internal/runtimeusage"
	"github.com/vibe-agi/vibermate/internal/runtimeuser"
)

// ScanUsage holds one read-only WAL snapshot for its version, policy, page keys
// and aggregates. It streams numeric buckets without an observation-count cap.
// The visitor must not re-enter the repository while this read is open.
func (store *Store) ScanUsage(ctx context.Context, query runtimeusage.AggregationQuery, userID runtimeuser.UserID, now time.Time, visit func(runtimeusage.UsageBucket) error) (runtimeusage.AggregationResult, error) {
	if err := query.Validate(); err != nil || now.IsZero() || visit == nil || (userID != "" && !userID.Valid()) {
		return runtimeusage.AggregationResult{}, runtimeusage.ErrInvalidQuery
	}
	operation, finish, err := store.operations.begin(ctx)
	if err != nil {
		return runtimeusage.AggregationResult{}, err
	}
	defer finish()
	tx, err := store.reads.BeginTx(operation, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return runtimeusage.AggregationResult{}, err
	}
	defer tx.Rollback()
	result, err := usageReadSnapshot(operation, tx, query, userID, now)
	if err != nil {
		return runtimeusage.AggregationResult{}, err
	}
	if query.Snapshot != "" && query.Snapshot != result.Snapshot {
		return runtimeusage.AggregationResult{}, runtimeusage.ErrSnapshotChanged
	}
	if query.KnownSnapshot == result.Snapshot {
		result.Unchanged = true
		return result, tx.Commit()
	}
	where, args := usageWhere(query.Period, userID, now)
	for _, filter := range query.Filters {
		where += " AND " + usageColumn(filter.Dimension) + "=?"
		args = append(args, filter.ID)
	}
	if query.Dimension == "" {
		err = scanUsageDays(operation, tx, query.Period, where, args, visit)
	} else {
		result.Groups, result.NextCursor, err = scanUsageGroups(operation, tx, query, result.Snapshot, where, args, visit)
	}
	if err != nil {
		return runtimeusage.AggregationResult{}, err
	}
	if err := tx.Commit(); err != nil {
		return runtimeusage.AggregationResult{}, err
	}
	return result, nil
}

func usageWhere(query runtimeusage.Query, userID runtimeuser.UserID, now time.Time) (string, []any) {
	from, until := query.Bounds()
	where := `occurred_at_unix_ms>=? AND occurred_at_unix_ms<? AND expires_at_unix_ms>?
 AND NOT EXISTS (SELECT 1 FROM runtime_usage_retention_caps
 WHERE sequence>after_sequence AND sequence<=through_sequence AND occurred_at_unix_ms<=?-retention_days*86400000)`
	args := []any{from.UnixMilli(), until.UnixMilli(), now.UnixMilli(), now.UnixMilli()}
	if userID != "" {
		where += " AND runtime_user_id=?"
		args = append(args, userID)
	}
	return where, args
}

// Only constant, allowlisted column names enter SQL. All values use bindings.
func usageColumn(dimension string) string {
	switch dimension {
	case "source", "client":
		return dimension
	case "profile":
		return "environment_id"
	case "account", "model", "caller", "project", "branch", "session", "exchange":
		return dimension + "_id"
	case "capture":
		return "capture_run_id"
	case "manualCapture":
		return "manual_capture_id"
	}
	panic("usage dimension was not validated")
}

func usageSnapshotAggregateSQL() string {
	return `SELECT coalesce(max(sequence),0),coalesce(min(expires_at_unix_ms),0) FROM runtime_usage_observations WHERE `
}

func usageReadSnapshot(ctx context.Context, tx *sql.Tx, query runtimeusage.AggregationQuery, userID runtimeuser.UserID, now time.Time) (runtimeusage.AggregationResult, error) {
	policy, err := scanUsagePolicy(tx.QueryRowContext(ctx, `SELECT enabled,retention_days,revision,collecting_since_unix_ms FROM runtime_usage_policy WHERE singleton=1`))
	if err != nil {
		return runtimeusage.AggregationResult{}, err
	}
	where, args := usageWhere(query.Period, userID, now)
	var latest, soonestExpiry, retentionThrough int64
	if err := tx.QueryRowContext(ctx, usageSnapshotAggregateSQL()+where, args...).Scan(&latest, &soonestExpiry); err != nil {
		return runtimeusage.AggregationResult{}, err
	}
	if err := tx.QueryRowContext(ctx, `SELECT coalesce(max(through_sequence),0) FROM runtime_usage_retention_caps`).Scan(&retentionThrough); err != nil {
		return runtimeusage.AggregationResult{}, err
	}
	// Hash rather than expose a global insertion sequence to a member. A change
	// outside that member's period/scope cannot alter their snapshot. MAX(sequence)
	// detects inserts; the soonest expiry fence detects rows disappearing as
	// now advances; retentionThrough detects hide-range caps — all without
	// COUNT(*) over the filtered observation set.
	data, err := json.Marshal(struct {
		Period           runtimeusage.Period
		User             runtimeuser.UserID
		Policy           runtimeusage.CollectionPolicy
		Latest           int64
		SoonestExpiry    int64
		RetentionThrough int64
		PricingRevision  string
	}{query.Period.Period(), userID, policy, latest, soonestExpiry, retentionThrough, query.PricingRevision})
	if err != nil {
		return runtimeusage.AggregationResult{}, err
	}
	digest := sha256.Sum256(data)
	return runtimeusage.AggregationResult{Collection: policy, Snapshot: hex.EncodeToString(digest[:]), Groups: []runtimeusage.GroupUsage{}}, nil
}

const usageBucketColumns = `model_id,status,input_tokens,cache_read_tokens,cache_write_tokens,output_tokens,reasoning_tokens`

func scanUsageDays(ctx context.Context, tx *sql.Tx, period runtimeusage.Query, where string, args []any, visit func(runtimeusage.UsageBucket) error) error {
	windows := period.DayWindows()
	values := make([]string, len(windows))
	boundaries := make([]any, 0, 3*len(windows)+len(args))
	for index, day := range windows {
		values[index] = "(?,?,?)"
		boundaries = append(boundaries, day.Date, day.From.UnixMilli(), day.Until.UnixMilli())
	}
	statement := `WITH days(date,starts,ends) AS (VALUES ` + strings.Join(values, ",") + `)
 SELECT days.date,` + usageBucketColumns + `,count(*)
 FROM days JOIN runtime_usage_observations ON occurred_at_unix_ms>=days.starts AND occurred_at_unix_ms<days.ends
 WHERE ` + where + ` GROUP BY days.date,` + usageBucketColumns + ` ORDER BY days.date`
	return scanUsageBuckets(ctx, tx, statement, append(boundaries, args...), true, visit)
}

type usageCursor struct {
	Snapshot string `json:"snapshot"`
	Query    string `json:"query"`
	Priced   bool   `json:"priced,omitempty"`
	NanoUSD  int64  `json:"nanoUsd,omitempty"`
	Calls    int    `json:"calls"`
	ID       string `json:"id"`
}

func usageGroupKey(query runtimeusage.AggregationQuery) string {
	filters := append([]runtimeusage.Filter(nil), query.Filters...)
	sort.Slice(filters, func(i, j int) bool { return filters[i].Dimension < filters[j].Dimension })
	if query.SortBy == runtimeusage.SortByCost {
		data, _ := json.Marshal(struct {
			Dimension string
			SortBy    string
			Filters   []runtimeusage.Filter
		}{query.Dimension, query.SortBy, filters})
		digest := sha256.Sum256(data)
		return hex.EncodeToString(digest[:])
	}
	data, _ := json.Marshal(struct {
		Dimension string
		Filters   []runtimeusage.Filter
	}{query.Dimension, filters})
	digest := sha256.Sum256(data)
	return hex.EncodeToString(digest[:])
}

type rankedCostGroup struct {
	id      string
	priced  bool
	nanoUSD int64
	calls   int
	buckets []runtimeusage.UsageBucket
}

func costGroupBefore(a, b rankedCostGroup) bool {
	if a.priced != b.priced {
		return a.priced
	}
	if a.nanoUSD != b.nanoUSD {
		return a.nanoUSD > b.nanoUSD
	}
	if a.calls != b.calls {
		return a.calls > b.calls
	}
	return a.id < b.id
}

func costGroupAfterCursor(g rankedCostGroup, c usageCursor) bool {
	if g.priced != c.Priced {
		return c.Priced && !g.priced
	}
	if g.nanoUSD != c.NanoUSD {
		return g.nanoUSD < c.NanoUSD
	}
	if g.calls != c.Calls {
		return g.calls < c.Calls
	}
	return g.id > c.ID
}

func decodeUsageCursor(raw, snapshot, key string, costOrder bool) (usageCursor, error) {
	var cursor usageCursor
	data, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil {
		return usageCursor{}, runtimeusage.ErrInvalidQuery
	}
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.DisallowUnknownFields()
	var extra any
	if err := decoder.Decode(&cursor); err != nil || !errors.Is(decoder.Decode(&extra), io.EOF) ||
		cursor.Calls < 1 || cursor.NanoUSD < 0 || len(cursor.ID) > 1024 || cursor.Query != key ||
		(!costOrder && (cursor.Priced || cursor.NanoUSD != 0)) ||
		(costOrder && !cursor.Priced && cursor.NanoUSD != 0) {
		return usageCursor{}, runtimeusage.ErrInvalidQuery
	}
	if cursor.Snapshot != snapshot {
		return usageCursor{}, runtimeusage.ErrSnapshotChanged
	}
	return cursor, nil
}

func rankAndSliceCostGroups(
	query runtimeusage.AggregationQuery,
	snapshot, key string,
	allBuckets []runtimeusage.UsageBucket,
) ([]rankedCostGroup, string, error) {
	var cursor usageCursor
	hasCursor := query.Cursor != ""
	if hasCursor {
		var err error
		cursor, err = decodeUsageCursor(query.Cursor, snapshot, key, true)
		if err != nil {
			return nil, "", err
		}
	}
	byID := map[string]*rankedCostGroup{}
	costs := map[string]*runtimeusage.CostEstimate{}
	for _, bucket := range allBuckets {
		totals := bucket.Totals(query.Prices)
		entry := byID[bucket.GroupID]
		if entry == nil {
			entry = &rankedCostGroup{id: bucket.GroupID}
			byID[bucket.GroupID] = entry
			costs[bucket.GroupID] = &runtimeusage.CostEstimate{}
		}
		entry.calls += totals.AgentAPICalls
		costs[bucket.GroupID].Add(totals.Cost)
		entry.buckets = append(entry.buckets, bucket)
	}
	ranked := make([]rankedCostGroup, 0, len(byID))
	for id, entry := range byID {
		cost := costs[id]
		entry.priced = cost.PricedCalls > 0
		entry.nanoUSD = cost.NanoUSD
		if hasCursor && !costGroupAfterCursor(*entry, cursor) {
			continue
		}
		ranked = append(ranked, *entry)
	}
	sort.Slice(ranked, func(i, j int) bool { return costGroupBefore(ranked[i], ranked[j]) })
	more := len(ranked) > query.Limit
	if more {
		ranked = ranked[:query.Limit]
	}
	var next string
	if more {
		last := ranked[len(ranked)-1]
		data, err := json.Marshal(usageCursor{
			Snapshot: snapshot,
			Query:    key,
			Priced:   last.priced,
			NanoUSD:  last.nanoUSD,
			Calls:    last.calls,
			ID:       last.id,
		})
		if err != nil {
			return nil, "", err
		}
		next = base64.RawURLEncoding.EncodeToString(data)
	}
	return ranked, next, nil
}

func scanUsageGroups(ctx context.Context, tx *sql.Tx, query runtimeusage.AggregationQuery, snapshot, where string, args []any, visit func(runtimeusage.UsageBucket) error) ([]runtimeusage.GroupUsage, string, error) {
	column := usageColumn(query.Dimension)
	key := usageGroupKey(query)
	if query.SortBy == runtimeusage.SortByCost {
		var allBuckets []runtimeusage.UsageBucket
		statement := `SELECT ` + column + `,` + usageBucketColumns + `,count(*) FROM runtime_usage_observations WHERE ` + where + ` GROUP BY ` + column + `,` + usageBucketColumns
		if err := scanUsageBuckets(ctx, tx, statement, args, false, func(bucket runtimeusage.UsageBucket) error {
			allBuckets = append(allBuckets, bucket)
			return nil
		}); err != nil {
			return nil, "", err
		}
		ranked, next, err := rankAndSliceCostGroups(query, snapshot, key, allBuckets)
		if err != nil || len(ranked) == 0 {
			return []runtimeusage.GroupUsage{}, next, err
		}
		placeholders := make([]string, len(ranked))
		labelArgs := append([]any(nil), args...)
		for index, item := range ranked {
			placeholders[index] = "?"
			labelArgs = append(labelArgs, item.id)
		}
		rows, err := tx.QueryContext(ctx, `SELECT `+column+`,max(sequence) FROM runtime_usage_observations WHERE `+where+` AND `+column+` IN (`+strings.Join(placeholders, ",")+`) GROUP BY `+column, labelArgs...)
		if err != nil {
			return nil, "", err
		}
		sequences := map[string]int64{}
		for rows.Next() {
			var id string
			var sequence int64
			if err = rows.Scan(&id, &sequence); err != nil {
				break
			}
			sequences[id] = sequence
		}
		if err = errors.Join(err, rows.Err(), rows.Close()); err != nil {
			return nil, "", err
		}
		groups := make([]runtimeusage.GroupUsage, len(ranked))
		for index, item := range ranked {
			groups[index] = runtimeusage.GroupUsage{
				Dimension:     query.Dimension,
				ID:            item.id,
				AgentAPICalls: item.calls,
			}
			if err := usageGroupLabel(ctx, tx, sequences[item.id], &groups[index]); err != nil {
				return nil, "", err
			}
			for _, bucket := range item.buckets {
				if err := visit(bucket); err != nil {
					return nil, "", err
				}
			}
		}
		return groups, next, nil
	}
	statement := `SELECT ` + column + `,count(*) AS calls,max(sequence) FROM runtime_usage_observations WHERE ` + where + ` GROUP BY ` + column
	pageArgs := append([]any(nil), args...)
	if query.Cursor != "" {
		cursor, err := decodeUsageCursor(query.Cursor, snapshot, key, false)
		if err != nil {
			return nil, "", err
		}
		statement += ` HAVING calls<? OR (calls=? AND ` + column + `>?)`
		pageArgs = append(pageArgs, cursor.Calls, cursor.Calls, cursor.ID)
	}
	statement += ` ORDER BY calls DESC,` + column + ` LIMIT ?`
	pageArgs = append(pageArgs, query.Limit+1)
	rows, err := tx.QueryContext(ctx, statement, pageArgs...)
	if err != nil {
		return nil, "", err
	}
	groups := make([]runtimeusage.GroupUsage, 0, query.Limit)
	sequences := make([]int64, 0, query.Limit)
	more := false
	for rows.Next() {
		if len(groups) == query.Limit {
			more = true
			break
		}
		group := runtimeusage.GroupUsage{Dimension: query.Dimension}
		var sequence int64
		if err := rows.Scan(&group.ID, &group.AgentAPICalls, &sequence); err != nil {
			rows.Close()
			return nil, "", err
		}
		groups = append(groups, group)
		sequences = append(sequences, sequence)
	}
	err = errors.Join(rows.Err(), rows.Close())
	if err != nil || len(groups) == 0 {
		return groups, "", err
	}
	// Only page labels touch JSON, at most MaxGroupPage rows, with the newest
	// frozen label for each ID. We never relabel history from mutable accounts.
	for index := range groups {
		if err := usageGroupLabel(ctx, tx, sequences[index], &groups[index]); err != nil {
			return nil, "", err
		}
	}
	placeholders := make([]string, len(groups))
	bucketArgs := append([]any(nil), args...)
	for index, group := range groups {
		placeholders[index] = "?"
		bucketArgs = append(bucketArgs, group.ID)
	}
	statement = `SELECT ` + column + `,` + usageBucketColumns + `,count(*) FROM runtime_usage_observations WHERE ` + where +
		` AND ` + column + ` IN (` + strings.Join(placeholders, ",") + `) GROUP BY ` + column + `,` + usageBucketColumns
	if err := scanUsageBuckets(ctx, tx, statement, bucketArgs, false, visit); err != nil {
		return nil, "", err
	}
	var next string
	if more {
		last := groups[len(groups)-1]
		data, err := json.Marshal(usageCursor{Snapshot: snapshot, Query: key, Calls: last.AgentAPICalls, ID: last.ID})
		if err != nil {
			return nil, "", err
		}
		next = base64.RawURLEncoding.EncodeToString(data)
	}
	return groups, next, nil
}

func usageGroupLabelExpressions(dimension string) (label, evidence string) {
	label, evidence = usageColumn(dimension), "''"
	switch dimension {
	case "profile":
		label = "coalesce(json_extract(observation_json,'$.environmentName'),'')"
	case "account":
		label = "coalesce(json_extract(observation_json,'$.accountName'),'')"
	case "caller":
		label = "coalesce(json_extract(observation_json,'$.attribution.callerLabel'),'')"
		evidence = "coalesce(json_extract(observation_json,'$.attribution.callerKind'),'')"
	case "project":
		label = "coalesce(json_extract(observation_json,'$.attribution.gitAtLaunch.repositoryName'),'')"
		evidence = "coalesce(json_extract(observation_json,'$.attribution.gitAtLaunch.repositorySource'),'')"
	case "branch":
		label = "coalesce(json_extract(observation_json,'$.attribution.gitAtLaunch.branch'),'')"
		evidence = "CASE WHEN branch_id='detached' THEN 'detached' WHEN branch_id<>'' THEN 'launch_snapshot' ELSE '' END"
	}
	return label, evidence
}

func usageGroupLabel(ctx context.Context, tx *sql.Tx, sequence int64, group *runtimeusage.GroupUsage) error {
	label, evidence := usageGroupLabelExpressions(group.Dimension)
	return tx.QueryRowContext(ctx, `SELECT `+label+`,`+evidence+` FROM runtime_usage_observations WHERE sequence=?`, sequence).Scan(&group.Label, &group.Evidence)
}

func scanUsageBuckets(ctx context.Context, tx *sql.Tx, statement string, args []any, daily bool, visit func(runtimeusage.UsageBucket) error) error {
	rows, err := tx.QueryContext(ctx, statement, args...)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var bucket runtimeusage.UsageBucket
		var key string
		var input, cacheRead, cacheWrite, output, reasoning sql.NullInt64
		if err := rows.Scan(&key, &bucket.Model, &bucket.Status, &input, &cacheRead, &cacheWrite, &output, &reasoning, &bucket.Calls); err != nil {
			return err
		}
		if bucket.Calls < 1 {
			return fmt.Errorf("invalid usage bucket count: %d", bucket.Calls)
		}
		if daily {
			bucket.Day = key
		} else {
			bucket.GroupID = key
		}
		value := func(number sql.NullInt64) protocolcore.UsageValue {
			return protocolcore.UsageValue{Known: number.Valid, Tokens: number.Int64}
		}
		bucket.Usage = protocolcore.Usage{
			InputUncached: value(input), CacheRead: value(cacheRead), CacheWrite: value(cacheWrite),
			Output: value(output), Reasoning: value(reasoning),
		}
		if err := visit(bucket); err != nil {
			return err
		}
	}
	return rows.Err()
}
