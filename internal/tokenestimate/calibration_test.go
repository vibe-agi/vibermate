package tokenestimate_test

import (
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"testing"

	"github.com/vibe-agi/vibermate/internal/anthropicresponses"
	"github.com/vibe-agi/vibermate/internal/protocolpath"
)

// The calibration of design 10 (probe Q10): the live probe of S14 sends each
// corpus body below to the public Responses API as the translated path
// encodes it (golden A's internal/anthropicresponses/testdata/claude-2.1.329/
// <body>.responses.json) and records the input_tokens the API reports in
// calibrationFixture:
//
//	{
//	  "probe": "when, with which key owner and models the counts were taken",
//	  "records": [{"body": "claude.007", "inputTokens": 12345}, ...]
//	}
//
// Every corpus body needs exactly one record, and the estimate of each must
// stay within calibrationTolerance of it. Until the probe has run the test
// estimates every body and skips.
const (
	calibrationFixture   = "testdata/calibration.json"
	calibrationCorpus    = "../productruntime/testdata/protocolgolden/requests"
	calibrationTolerance = 0.20
)

// calibrationBodies are the ten Claude Code 2.1.329 requests of design 15.3,
// the S2 corpus read in place.
var calibrationBodies = []string{
	"claude.007",
	"claude-tools.007",
	"claude-tools.008",
	"claude-interactive.003",
	"claude-interactive.005",
	"claude-interactive-tools.004",
	"claude-interactive-tools.005",
	"claude-interactive-tools.006",
	"claude-models.003",
	"claude-models.007",
}

// calibrationModels is golden A's model mapping, the preset's first
// candidates; the estimate does not depend on it, the probe's request does.
var calibrationModels = map[string]string{
	"claude-opus-5-5":   "gpt-6.2-astra",
	"claude-sonnet-5-5": "gpt-6.2-sol",
	"claude-haiku-5-5":  "gpt-6-luna",
}

type calibrationFile struct {
	Probe   string              `json:"probe"`
	Records []calibrationRecord `json:"records"`
}

type calibrationRecord struct {
	Body        string `json:"body"`
	InputTokens int    `json:"inputTokens"`
}

// corpusEstimates counts every corpus body as the translated path would send
// it, with golden A's context.
func corpusEstimates(t *testing.T) map[string]int {
	t.Helper()
	path, err := anthropicresponses.NewProtocolPath(anthropicresponses.DefaultOptions())
	if err != nil {
		t.Fatal(err)
	}
	providerContext := protocolpath.ProviderContext{
		Target:           protocolpath.TargetOpenAIPlatform,
		ReasoningBinding: protocolpath.NewReasoningBinding("target.openai.official", "golden-account"),
	}
	estimates := make(map[string]int, len(calibrationBodies))
	for _, name := range calibrationBodies {
		body, err := os.ReadFile(filepath.Join(calibrationCorpus, name+".json"))
		if err != nil {
			t.Fatal(err)
		}
		request, _, err := path.Client().DecodeRequest(body)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		mapped, ok := calibrationModels[request.RequestedModel]
		if !ok {
			t.Fatalf("%s: no mapping for %s", name, request.RequestedModel)
		}
		if request, err = request.WithEffectiveModel(mapped); err != nil {
			t.Fatal(err)
		}
		estimate, err := path.CountInputTokens(providerContext, request)
		if err != nil || estimate <= 0 {
			t.Fatalf("%s: estimate %d, %v", name, estimate, err)
		}
		if again, err := path.CountInputTokens(providerContext, request); err != nil || again != estimate {
			t.Fatalf("%s: the estimate changed from %d to %d (%v)", name, estimate, again, err)
		}
		estimates[name] = estimate
	}
	return estimates
}

func TestEstimateStaysWithinTwentyPercentOfTheLiveProbe(t *testing.T) {
	estimates := corpusEstimates(t)
	raw, err := os.ReadFile(calibrationFixture)
	if errors.Is(err, fs.ErrNotExist) {
		t.Skipf("needs the real input_tokens the S14 live probe records in %s; estimates %v", calibrationFixture, estimates)
	}
	if err != nil {
		t.Fatal(err)
	}
	var calibration calibrationFile
	if err := json.Unmarshal(raw, &calibration); err != nil {
		t.Fatalf("%s: %v", calibrationFixture, err)
	}
	if calibration.Probe == "" {
		t.Fatalf("%s does not say which probe it records", calibrationFixture)
	}
	var recorded []string
	for _, record := range calibration.Records {
		estimate, known := estimates[record.Body]
		if !known || slices.Contains(recorded, record.Body) || record.InputTokens <= 0 {
			t.Fatalf("%s: record %+v is not one count of a corpus body", calibrationFixture, record)
		}
		recorded = append(recorded, record.Body)
		ratio := float64(estimate) / float64(record.InputTokens)
		if ratio < 1-calibrationTolerance || ratio > 1+calibrationTolerance {
			t.Errorf("%s: estimate %d is %.0f%% of the %d input tokens the API counted", record.Body, estimate, 100*ratio, record.InputTokens)
		}
	}
	if len(recorded) != len(calibrationBodies) {
		t.Fatalf("%s records %d of the %d corpus bodies", calibrationFixture, len(recorded), len(calibrationBodies))
	}
}
