package environment

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"slices"
	"testing"
)

// Glob model mappings (design 11.1): "*" is the only special character, the
// precedence is exact, then most literal bytes, then the lexically smallest
// pattern, and nothing about an aggregate without globs changes.

func mappedFixture(t *testing.T, mappings ...ModelMapping) Environment {
	t.Helper()
	value := fixture(t, "work", mustOrigin(t, "https://relay.example"))
	policy := &value.ClientEndpoints[0].ProtocolPlans[0].Destination.Upstream.Routes[0].ModelPolicy
	policy.Mode = ModelModeMap
	policy.Mappings = mappings
	return value
}

func compiledMappedRoute(t *testing.T, value Environment) CompiledRoutePlan {
	t.Helper()
	snapshot := mustCompile(t, value)
	endpoint, ok := snapshot.LookupCompiledClientOrigin(mustOrigin(t, "https://relay.example"))
	if !ok {
		t.Fatal("compiled endpoint is missing")
	}
	routes, exists := endpoint.ProtocolPlans()[0].UpstreamRouteSet()
	if !exists {
		t.Fatal("compiled upstream RouteSet is missing")
	}
	route, err := routes.DefaultRoute()
	if err != nil {
		t.Fatal(err)
	}
	return route
}

func glob(requested, upstream string) ModelMapping {
	return ModelMapping{RequestedModel: requested, UpstreamModel: upstream, Match: ModelMatchGlob}
}

func exact(requested, upstream string) ModelMapping {
	return ModelMapping{RequestedModel: requested, UpstreamModel: upstream}
}

func TestModelGlobMatchesOnlyTheStar(t *testing.T) {
	t.Parallel()
	for _, test := range []struct {
		pattern, value string
		want           bool
	}{
		{"claude-*", "claude-opus-5-5", true},
		{"claude-*", "claude-", true},
		{"claude-*", "claude", false},
		{"claude-*", "Claude-opus-5-5", false},
		{"claude-*", "xclaude-opus", false},
		{"claude-*opus*", "claude-opus-5-5-20261101", true},
		{"claude-*opus*", "claude-3-opus", true},
		{"claude-*opus*", "claude-sonnet-5-5", false},
		{"claude-*opus*", "claude-opu", false},
		{"*-mini", "gpt-6-mini", true},
		{"*-mini", "gpt-6-mini-2", false},
		{"a*b*c", "abc", true},
		{"a*b*c", "axxbyyc", true},
		{"a*b*c", "abcbc", true},
		{"a*b*c", "acb", false},
		{"a*a*a", "aaaa", true},
		{"a*a*a", "aa", false},
		{"****abc", "abc", true},
		// "*" crosses "/" and ":"; "?", "[", "]" and "\" are literal bytes.
		{"relay/*:model", "relay/custom/deep:model", true},
		{"relay?*", "relayx-model", false},
		{"relay?*", "relay?-model", true},
		{"[abc]*", "a-model", false},
		{"[abc]*", "[abc]-model", true},
		{"m\\*", "m\\x", true},
		{"m\\*", "m*", false},
		// Non-ASCII literals match by bytes, which equals by characters.
		{"\u6a21\u578b-*", "\u6a21\u578b-large", true},
		{"*\u578b*", "\u6a21\u578b-large", true},
		{"*\u578b*", "\u6a21\u6a21-large", false},
	} {
		if got := matchModelGlob(test.pattern, test.value); got != test.want {
			t.Errorf("matchModelGlob(%q, %q) = %t, want %t", test.pattern, test.value, got, test.want)
		}
	}
}

func TestModelMappingPrecedenceIsExactThenMostSpecificThenLexical(t *testing.T) {
	t.Parallel()
	mappings := []ModelMapping{
		glob("claude-*", "provider-default"),
		glob("claude-*opus*", "provider-opus"),
		glob("claude-*haiku*", "provider-haiku"),
		exact("claude-opus-5-5", "provider-exact-opus"),
		// An exact entry whose name contains "*" stays exact.
		exact("claude-*sonnet*", "provider-literal-star"),
		// Equal literal bytes (8 each): the lexically smaller pattern wins.
		glob("claude-*5*", "provider-five"),
		glob("claude-*o*", "provider-o"),
	}
	probes := []struct{ requested, want string }{
		// Design 11.1's example: 11 literal bytes before 7.
		{"claude-opus-5-5-20261101", "provider-opus"},
		{"claude-opus-5-5", "provider-exact-opus"},
		{"claude-haiku-5-5", "provider-haiku"},
		{"claude-*sonnet*", "provider-literal-star"},
		// claude-*sonnet* is not a pattern, and claude-*5* outranks claude-*.
		{"claude-sonnet-5-5", "provider-five"},
		{"claude-sonnet-x", "provider-o"},
		{"claude-fable", "provider-default"},
		{"claude-zz", "provider-default"},
		{"gpt-6.1-terra", ""},
		{"Claude-opus-5-5", ""},
	}
	resolve := func(t *testing.T, policy ModelPolicy) {
		t.Helper()
		for _, probe := range probes {
			got, mapped := policy.ResolveMapping(probe.requested)
			if mapped != (probe.want != "") || got != probe.want {
				t.Errorf("ResolveMapping(%q) = %q, %t, want %q", probe.requested, got, mapped, probe.want)
			}
		}
	}
	// The precedence does not depend on list order: every rotation and the
	// reverse resolve alike.
	for shift := range mappings {
		rotated := append(slices.Clone(mappings[shift:]), mappings[:shift]...)
		resolve(t, ModelPolicy{Revision: 1, Mode: ModelModeMap, Mappings: rotated})
		reversed := slices.Clone(rotated)
		slices.Reverse(reversed)
		resolve(t, ModelPolicy{Revision: 1, Mode: ModelModeMap, Mappings: reversed})
	}
	// And the compiled Route, after the canonical sort, agrees.
	route := compiledMappedRoute(t, mappedFixture(t, slices.Clone(mappings)...))
	for _, probe := range probes {
		got, mapped := route.ResolveModelMapping(probe.requested)
		if mapped != (probe.want != "") || got != probe.want {
			t.Errorf("compiled ResolveModelMapping(%q) = %q, %t, want %q", probe.requested, got, mapped, probe.want)
		}
	}
}

func TestModelGlobValidation(t *testing.T) {
	t.Parallel()
	many := func(count int) []ModelMapping {
		mappings := make([]ModelMapping, 0, count+1)
		for index := range count {
			mappings = append(mappings, glob(fmt.Sprintf("model-%02d-*", index), "provider"))
		}
		// Exact entries do not count toward the pattern bound.
		return append(mappings, exact("model-exact", "provider"))
	}
	for _, test := range []struct {
		name     string
		mappings []ModelMapping
		valid    bool
	}{
		{"one star", []ModelMapping{glob("abc*", "p")}, true},
		{"four stars", []ModelMapping{glob("*a*b*c*", "p")}, true},
		{"leading stars", []ModelMapping{glob("****abc", "p")}, true},
		{"three literal bytes", []ModelMapping{glob("ab*c", "p")}, true},
		{"non-ASCII literal bytes", []ModelMapping{glob("\u6a21*", "p")}, true},
		{"no star", []ModelMapping{glob("claude-opus", "p")}, false},
		{"five stars", []ModelMapping{glob("*a*b*c*d*", "p")}, false},
		{"two literal bytes", []ModelMapping{glob("a*b", "p")}, false},
		{"only stars", []ModelMapping{glob("**", "p")}, false},
		{"control character", []ModelMapping{glob("claude-*\n", "p")}, false},
		{"empty upstream", []ModelMapping{glob("claude-*", "")}, false},
		{"32 patterns", many(MaxRouteModelGlobs), true},
		{"33 patterns", many(MaxRouteModelGlobs + 1), false},
		{"unknown match", []ModelMapping{{RequestedModel: "claude-*", UpstreamModel: "p", Match: "regex"}}, false},
		{"spelled exact", []ModelMapping{{RequestedModel: "claude-opus", UpstreamModel: "p", Match: "exact"}}, false},
		{"same pattern twice", []ModelMapping{glob("claude-*", "p"), glob("claude-*", "q")}, false},
		{"exact and glob share a name", []ModelMapping{exact("claude-*", "p"), glob("claude-*", "q")}, true},
		// The canonical sort orders by upstream before match, so these two
		// exact entries are not adjacent: the duplicate check must not rely
		// on adjacency.
		{"duplicate exact around a glob", []ModelMapping{exact("x*yz", "a"), glob("x*yz", "b"), exact("x*yz", "c")}, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			value := mappedFixture(t, test.mappings...)
			_, compileErr := testCompiler(t, accountCatalogFor(value)).Compile(value)
			_, restoreErr := testCompiler(t, nil).Restore(value)
			_, canonicalErr := CanonicalJSON(value)
			for name, err := range map[string]error{"Compile": compileErr, "Restore": restoreErr, "CanonicalJSON": canonicalErr} {
				if test.valid && err != nil {
					t.Errorf("%s refused a valid policy: %v", name, err)
				}
				if !test.valid && !errors.Is(err, ErrInvalidEnvironment) {
					t.Errorf("%s accepted an invalid policy: %v", name, err)
				}
			}
		})
	}
}

func TestModelMappingCanonicalOrderIsStableAcrossInputOrder(t *testing.T) {
	t.Parallel()
	// Same requested and upstream with differing Match, and same requested
	// with differing upstream and Match: upstream orders before Match.
	mappings := []ModelMapping{
		glob("claude-*", "provider"),
		exact("claude-*", "provider"),
		glob("claude-*opus*", "provider-opus"),
		exact("claude-opus-5-5", "provider-opus"),
		exact("claude-x*", "b"),
		glob("claude-x*", "a"),
	}
	var want []byte
	for shift := range mappings {
		for _, reverse := range []bool{false, true} {
			order := append(slices.Clone(mappings[shift:]), mappings[:shift]...)
			if reverse {
				slices.Reverse(order)
			}
			encoded, err := CanonicalJSON(mappedFixture(t, order...))
			if err != nil {
				t.Fatal(err)
			}
			if want == nil {
				want = encoded
				continue
			}
			if !bytes.Equal(encoded, want) {
				t.Fatalf("input order changed the canonical bytes:\n%s\n%s", encoded, want)
			}
		}
	}
	compiled := mustCompile(t, mappedFixture(t, slices.Clone(mappings)...)).Aggregate().ClientEndpoints[0].ProtocolPlans[0].Destination.Upstream.Routes[0].ModelPolicy.Mappings
	wantOrder := []ModelMapping{
		exact("claude-*", "provider"),
		glob("claude-*", "provider"),
		glob("claude-*opus*", "provider-opus"),
		exact("claude-opus-5-5", "provider-opus"),
		glob("claude-x*", "a"),
		exact("claude-x*", "b"),
	}
	if !slices.Equal(compiled, wantOrder) {
		t.Fatalf("canonical order = %+v, want %+v", compiled, wantOrder)
	}
}

// The fixture's canonical bytes and digest were recorded before ModelMapping
// gained Match. An exact-only aggregate, including an exact name that holds
// "*", must keep both byte for byte.
func TestModelMappingDigestWithoutGlobsIsUnchanged(t *testing.T) {
	t.Parallel()
	const pinnedDigest = "f712c59734388781caa422377d267a53ab318dd20df07c3893f9929e301ec975"
	raw, err := os.ReadFile("testdata/model_mapping_exact.json")
	if err != nil {
		t.Fatal(err)
	}
	want := bytes.TrimSuffix(raw, []byte("\n"))
	if bytes.Contains(want, []byte(`"match"`)) {
		t.Fatal("the pinned fixture must predate the match member")
	}
	candidate, err := DecodeCanonicalJSON(want)
	if err != nil {
		t.Fatal(err)
	}
	snapshot, err := testCompiler(t, nil).Restore(candidate)
	if err != nil {
		t.Fatal(err)
	}
	got, err := CanonicalJSON(snapshot.Aggregate())
	if err != nil || !bytes.Equal(got, want) || snapshot.Digest().String() != pinnedDigest {
		t.Fatalf("exact-only aggregate changed: digest=%s err=%v\n%s", snapshot.Digest(), err, got)
	}
	rebuilt := mappedFixture(t,
		exact("claude-sonnet-5-5", "relay/custom:model_2"),
		exact("claude-*", "relay:literal-star"),
		exact("claude-haiku-5-5", " relay:opaque "),
	)
	if digest, err := Digest(rebuilt); err != nil || digest.String() != pinnedDigest {
		t.Fatalf("the same aggregate built in code has digest %s, %v", digest, err)
	}
	route := compiledMappedRoute(t, rebuilt)
	if upstream, mapped := route.ResolveModelMapping("claude-*"); !mapped || upstream != "relay:literal-star" {
		t.Fatalf("the exact star name resolved to %q, %t", upstream, mapped)
	}
	if _, mapped := route.ResolveModelMapping("claude-opus-5-5"); mapped {
		t.Fatal("an exact name holding \"*\" matched as a pattern")
	}
}

func TestModelGlobIsPartOfTheCanonicalJSONAndDigest(t *testing.T) {
	t.Parallel()
	exactOnly := mappedFixture(t, exact("claude-*", "provider"))
	globbed := mappedFixture(t, glob("claude-*", "provider"))
	exactJSON, err := CanonicalJSON(exactOnly)
	if err != nil {
		t.Fatal(err)
	}
	globJSON, err := CanonicalJSON(globbed)
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(exactJSON, []byte(`"match"`)) {
		t.Fatalf("an exact mapping wrote a match member: %s", exactJSON)
	}
	if !bytes.Contains(globJSON, []byte(`{"requestedModel":"claude-*","upstreamModel":"provider","match":"glob"}`)) {
		t.Fatalf("a glob mapping lost its match member: %s", globJSON)
	}
	exactDigest, _ := Digest(exactOnly)
	globDigest, _ := Digest(globbed)
	if exactDigest == globDigest {
		t.Fatal("turning an exact mapping into a pattern did not change the digest")
	}
	decoded, err := DecodeCanonicalJSON(globJSON)
	if err != nil {
		t.Fatal(err)
	}
	mappings := decoded.ClientEndpoints[0].ProtocolPlans[0].Destination.Upstream.Routes[0].ModelPolicy.Mappings
	if len(mappings) != 1 || mappings[0].Match != ModelMatchGlob {
		t.Fatalf("decoded mappings = %+v", mappings)
	}
	// A spelled-out empty match is the same exact mapping, not a second form.
	spelled := bytes.Replace(exactJSON, []byte(`"upstreamModel":"provider"}`), []byte(`"upstreamModel":"provider","match":""}`), 1)
	if bytes.Equal(spelled, exactJSON) {
		t.Fatal("fixture edit did not apply")
	}
	if _, err := DecodeCanonicalJSON(spelled); err == nil {
		t.Fatal("a non-canonical spelled-out exact match was accepted as stored bytes")
	}
}

func TestModelAliasesAreExactOnly(t *testing.T) {
	t.Parallel()
	route := compiledMappedRoute(t, mappedFixture(t,
		glob("claude-*", "provider-default"),
		exact("claude-opus-5-5", "provider-opus"),
		glob("claude-*opus*", "provider-opus"),
		exact("claude-*", "provider-star"),
	))
	aliases := route.ModelAliases()
	want := []ModelMapping{exact("claude-*", "provider-star"), exact("claude-opus-5-5", "provider-opus")}
	if !slices.Equal(aliases, want) {
		t.Fatalf("aliases = %+v, want %+v", aliases, want)
	}
	aliases[0].UpstreamModel = "changed"
	if upstream, _ := route.ResolveModelMapping("claude-*"); upstream != "provider-star" {
		t.Fatal("the alias view mutated the frozen route")
	}
	globOnly := compiledMappedRoute(t, mappedFixture(t, glob("claude-*", "provider-default")))
	if aliases := globOnly.ModelAliases(); len(aliases) != 0 {
		t.Fatalf("a glob-only route advertised aliases %+v", aliases)
	}
}

func BenchmarkResolveModelMappingWithPresetGlobs(b *testing.B) {
	policy := ModelPolicy{Revision: 1, Mode: ModelModeMap, Mappings: []ModelMapping{
		glob("claude-*", "gpt-6.2-sol"),
		glob("claude-*fable*", "gpt-6.2-astra"),
		glob("claude-*haiku*", "gpt-6-luna"),
		glob("claude-*opus*", "gpt-6.2-astra"),
		glob("claude-*sonnet*", "gpt-6.2-sol"),
	}}
	requested := "claude-opus-5-5-20261101"
	b.ReportAllocs()
	for b.Loop() {
		if upstream, _ := policy.ResolveMapping(requested); upstream != "gpt-6.2-astra" {
			b.Fatal(upstream)
		}
	}
}
