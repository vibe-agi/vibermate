package runtimepersistence

import (
	"context"
	"errors"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/activity"
	"github.com/vibe-agi/vibermate/internal/modelcatalog"
	"github.com/vibe-agi/vibermate/internal/protocolcore"
	"github.com/vibe-agi/vibermate/internal/runtimeusage"
	"github.com/vibe-agi/vibermate/internal/runtimeuser"
)

type costSortClock struct{ now time.Time }

func (c costSortClock) Now() time.Time { return c.now }

func testCostSortPrices(t *testing.T, now time.Time) *modelcatalog.ReferencePrices {
	t.Helper()
	return &modelcatalog.ReferencePrices{
		Clock: costSortClock{now: now},
		Fetch: func(context.Context) (*http.Response, error) {
			return &http.Response{
				StatusCode: http.StatusOK,
				Body: io.NopCloser(strings.NewReader(`{
					"anthropic": {"models": {"claude-expensive": {"cost": {"input": 15, "output": 75}}}},
					"openai": {"models": {"gpt-cheap": {"cost": {"input": 1, "output": 2}}}}
				}`)),
			}, nil
		},
	}
}

func TestUsageCostSortOrdersAcrossPagesAndPutsUnpricedLast(t *testing.T) {
	ctx := context.Background()
	now := time.Date(2026, 9, 28, 12, 0, 0, 0, time.UTC)
	known := func(n int64) protocolcore.UsageValue {
		return protocolcore.UsageValue{Known: true, Tokens: n, Source: "test"}
	}
	prices := testCostSortPrices(t, now)

	// 1) Expensive model: 1 call, 100k output -> $7.50
	// 2) Partial model: 1 call with missing input, 20k output -> >= $1.50
	// 3) Cheap model: 5 calls, 1k output each -> $0.01 (most calls, low cost)
	// 4) Unpriced model: 3 calls, unknown model -> unpriced (must appear last)
	observations := []runtimeusage.Observation{
		{
			ExchangeID: "exp-1", Source: "local", StartedAt: now, OccurredAt: now,
			Status: activity.StatusSucceeded, UpstreamModel: "claude-expensive", Client: "claude",
			Usage: protocolcore.Usage{InputUncached: known(0), Output: known(100_000)},
		},
		{
			ExchangeID: "part-1", Source: "local", StartedAt: now, OccurredAt: now,
			Status: activity.StatusSucceeded, UpstreamModel: "claude-expensive", Client: "codex",
			Usage: protocolcore.Usage{Output: known(20_000)},
		},
		{
			ExchangeID: "unpriced-1", Source: "local", StartedAt: now, OccurredAt: now,
			Status: activity.StatusSucceeded, UpstreamModel: "custom-unpriced", Client: "other",
			Usage: protocolcore.Usage{InputUncached: known(50_000), Output: known(50_000)},
		},
	}
	for i := range 5 {
		observations = append(observations, runtimeusage.Observation{
			ExchangeID: "cheap-" + string(rune('a'+i)), Source: "local", StartedAt: now, OccurredAt: now,
			Status: activity.StatusSucceeded, UpstreamModel: "gpt-cheap", Client: "cheap-agent",
			Usage: protocolcore.Usage{InputUncached: known(0), Output: known(1_000)},
		})
	}
	for i := range 2 {
		observations = append(observations, runtimeusage.Observation{
			ExchangeID: "unpriced-extra-" + string(rune('a'+i)), Source: "local", StartedAt: now, OccurredAt: now,
			Status: activity.StatusSucceeded, UpstreamModel: "custom-unpriced", Client: "other",
			Usage: protocolcore.Usage{InputUncached: known(50_000), Output: known(50_000)},
		})
	}

	verifyProjector := func(t *testing.T, projector *runtimeusage.Projector, user runtimeuser.UserID) {
		t.Helper()
		period, err := runtimeusage.NewQuery("2026-09-28", "2026-09-29", "UTC")
		if err != nil {
			t.Fatal(err)
		}
		page1, err := projector.Report(ctx, runtimeusage.AggregationQuery{
			Period:    period,
			Dimension: "client",
			SortBy:    runtimeusage.SortByCost,
			Limit:     2,
		})
		if err != nil {
			t.Fatal(err)
		}
		if len(page1.Groups) != 2 || page1.NextCursor == "" {
			t.Fatalf("page1 groups=%d next=%q", len(page1.Groups), page1.NextCursor)
		}
		if page1.Groups[0].ID != "claude" || page1.Groups[1].ID != "codex" {
			t.Fatalf("page1 order = [%s, %s], want [claude, codex]", page1.Groups[0].ID, page1.Groups[1].ID)
		}
		if page1.Groups[1].Cost.PartialCalls != 1 {
			t.Fatalf("expected partial call on codex, got %+v", page1.Groups[1].Cost)
		}

		// Reusing a cost cursor on calls order must be rejected.
		if _, err := projector.Report(ctx, runtimeusage.AggregationQuery{
			Period:    period,
			Dimension: "client",
			SortBy:    runtimeusage.SortByCalls,
			Limit:     2,
			Cursor:    page1.NextCursor,
			Snapshot:  page1.Snapshot,
		}); !errors.Is(err, runtimeusage.ErrInvalidQuery) {
			t.Fatalf("expected ErrInvalidQuery on cross-sort cursor, got %v", err)
		}

		page2, err := projector.Report(ctx, runtimeusage.AggregationQuery{
			Period:    period,
			Dimension: "client",
			SortBy:    runtimeusage.SortByCost,
			Limit:     2,
			Cursor:    page1.NextCursor,
			Snapshot:  page1.Snapshot,
		})
		if err != nil {
			t.Fatal(err)
		}
		if len(page2.Groups) != 2 || page2.NextCursor != "" {
			t.Fatalf("page2 groups=%d next=%q", len(page2.Groups), page2.NextCursor)
		}
		if page2.Groups[0].ID != "cheap-agent" || page2.Groups[1].ID != "other" {
			t.Fatalf("page2 order = [%s, %s], want [cheap-agent, other]", page2.Groups[0].ID, page2.Groups[1].ID)
		}
		if page2.Groups[1].Cost.PricedCalls != 0 || page2.Groups[1].Cost.UnpricedCalls != 3 {
			t.Fatalf("unpriced group cost mismatch: %+v", page2.Groups[1].Cost)
		}

		// Default call-count sort still puts cheap-agent (5 calls) first.
		byCalls, err := projector.Report(ctx, runtimeusage.AggregationQuery{
			Period:    period,
			Dimension: "client",
			Limit:     4,
		})
		if err != nil {
			t.Fatal(err)
		}
		if len(byCalls.Groups) != 4 || byCalls.Groups[0].ID != "cheap-agent" || byCalls.Groups[1].ID != "other" {
			t.Fatalf("calls order = %+v, want cheap-agent then other", byCalls.Groups)
		}
		_ = user
	}

	t.Run("Store", func(t *testing.T) {
		store := openTestStore(t, filepath.Join(t.TempDir(), "usage.db"))
		defer shutdownTestStore(t, store)
		for _, obs := range observations {
			insertUsageFixture(t, store, obs, now.Add(24*time.Hour))
		}
		projector, err := runtimeusage.New(runtimeusage.Options{
			Ledger: store,
			Clock:  costSortClock{now: now},
			Prices: prices,
		})
		if err != nil {
			t.Fatal(err)
		}
		verifyProjector(t, projector, "")
	})

	t.Run("UsageInspectionReader", func(t *testing.T) {
		fixture := newUsageInspectionFixture(t)
		fixture.now = now
		for _, obs := range observations {
			obs.UserID = fixture.user
			obs.CaptureRunID = "usage-owner"
			fixture.put(t, true, obs, now.Add(24*time.Hour), 2)
		}
		projector, err := runtimeusage.New(runtimeusage.Options{
			Reader:   fixture.reader,
			Policies: fixture.control.store,
			Clock:    costSortClock{now: now},
			Prices:   prices,
		})
		if err != nil {
			t.Fatal(err)
		}
		verifyProjector(t, projector, fixture.user)
	})
}
