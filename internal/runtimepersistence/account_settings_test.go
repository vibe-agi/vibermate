package runtimepersistence

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/vibe-agi/vibermate/internal/cyberaccess"
	"github.com/vibe-agi/vibermate/internal/egressnetwork"
	"github.com/vibe-agi/vibermate/internal/egressprofile"
	"github.com/vibe-agi/vibermate/internal/originidentity"
	"github.com/vibe-agi/vibermate/internal/provideraccount"
	"github.com/vibe-agi/vibermate/internal/providerauth"
	"github.com/vibe-agi/vibermate/internal/secretstore"
)

func TestAccountSettingsPersistExplicitConsentInOneRecord(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "runtime.db")
	open := func() *Store {
		control, err := OpenControl(ctx, ControlOptions{DatabasePath: path, LayoutID: "account-settings", BusyTimeout: DefaultBusyTimeout, CommitReconcileTimeout: DefaultCommitReconcileTimeout})
		if err != nil {
			t.Fatal(err)
		}
		return control.store
	}
	store := open()
	ref, _ := secretstore.ParseReference("secret://provider-account/settings")
	origin, _ := originidentity.ParseProviderOrigin("https://chatgpt.com")
	now := time.Unix(1786200000, 0).UTC()
	account := provideraccount.Account{ID: "settings", DisplayName: "Settings", Origin: origin, RealmID: "openai.chatgpt", Driver: providerauth.CodexOAuthDriverRef(), SecretRef: ref, State: provideraccount.StateActive, Revision: 1, AssociationRevision: 1, SettingsRevision: 1, CreatedAt: now, UpdatedAt: now}
	if result, err := store.ProviderAccountRepository().Write(ctx, 0, account); err != nil || result.Outcome != provideraccount.CommitCommitted {
		t.Fatalf("create: %+v %v", result, err)
	}
	loaded, exists, err := store.ProviderAccountRepository().Load(ctx, account.ID)
	if err != nil || !exists || loaded.AutomaticRefresh || loaded.CyberAccessProgram != cyberaccess.Standard || loaded.SettingsRevision != 1 {
		t.Fatalf("explicit consent changed: %+v %v", loaded, err)
	}
	account.AutomaticRefresh = true
	account.EgressProfile = egressprofile.Direct()
	account.EgressProfile.ID = "profile.us"
	account.EgressProfile.DisplayName = "US"
	account.EgressProfile.Policy.Proxy = egressnetwork.ProxyPolicy{Kind: egressnetwork.ProxySOCKS5, Endpoint: "127.0.0.1:1080"}
	for index, preference := range []cyberaccess.Preference{cyberaccess.Standard, cyberaccess.Blue, cyberaccess.Red, cyberaccess.Standard} {
		expected := uint64(index + 1)
		account.CyberAccessProgram = preference
		account.SettingsRevision = expected + 1
		if result, err := store.ProviderAccountRepository().WriteSettings(ctx, expected, account); err != nil || result.Outcome != provideraccount.CommitCommitted {
			t.Fatalf("settings %s: %+v %v", preference.WireValue(), result, err)
		}
		if result, err := store.ProviderAccountRepository().WriteSettings(ctx, expected, account); err != nil || result.Outcome != provideraccount.CommitConflict {
			t.Fatalf("stale CAS: %+v %v", result, err)
		}
		if err := store.Shutdown(ctx); err != nil {
			t.Fatal(err)
		}
		store = open()
		loaded, exists, err = store.ProviderAccountRepository().Load(ctx, account.ID)
		if err != nil || !exists || loaded != account {
			t.Fatalf("restart changed %s settings: %+v %v", preference.WireValue(), loaded, err)
		}
	}
	defer store.Shutdown(ctx)
	for _, invalid := range []any{nil, "", "unknown", "follow_client", true, false} {
		if _, err := store.database.ExecContext(ctx, `UPDATE provider_accounts SET cyber_access_program=? WHERE account_id=?`, invalid, account.ID.String()); err == nil {
			t.Fatalf("database accepted invalid preference %#v", invalid)
		}
	}
	if result, err := store.ProviderAccountRepository().Delete(ctx, account.ID, 1); err != nil || result.Outcome != provideraccount.CommitCommitted {
		t.Fatalf("delete: %+v %v", result, err)
	}
	var rows int
	if err := store.database.QueryRowContext(ctx, `SELECT count(*) FROM provider_accounts`).Scan(&rows); err != nil || rows != 0 {
		t.Fatal("deleted account remained", rows, err)
	}
	if err := store.database.QueryRowContext(ctx, `SELECT count(*) FROM sqlite_schema WHERE name IN ('provider_account_settings','provider_account_settings_schema')`).Scan(&rows); err != nil || rows != 0 {
		t.Fatal("runtime created a second account settings schema", rows, err)
	}
}

func TestAccountSettingsPersistAllowTranslatedClients(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "runtime.db")
	open := func() *Store {
		control, err := OpenControl(ctx, ControlOptions{DatabasePath: path, LayoutID: "account-translated", BusyTimeout: DefaultBusyTimeout, CommitReconcileTimeout: DefaultCommitReconcileTimeout})
		if err != nil {
			t.Fatal(err)
		}
		return control.store
	}
	store := open()
	ref, _ := secretstore.ParseReference("secret://provider-account/chatgpt-opt-in")
	origin, _ := originidentity.ParseProviderOrigin("https://chatgpt.com")
	now := time.Unix(1786200000, 0).UTC()
	account := provideraccount.Account{
		ID:                  "chatgpt-opt-in",
		DisplayName:         "ChatGPT Opt-In",
		Origin:              origin,
		RealmID:             "openai.chatgpt",
		Driver:              providerauth.CodexOAuthDriverRef(),
		SecretRef:           ref,
		State:               provideraccount.StateActive,
		Revision:            1,
		AssociationRevision: 1,
		SettingsRevision:    1,
		CreatedAt:           now,
		UpdatedAt:           now,
	}
	if result, err := store.ProviderAccountRepository().Write(ctx, 0, account); err != nil || result.Outcome != provideraccount.CommitCommitted {
		t.Fatalf("create: %+v %v", result, err)
	}
	var rawDefault string
	if err := store.database.QueryRowContext(ctx, `SELECT egress_profile_json FROM provider_accounts WHERE account_id=?`, account.ID.String()).Scan(&rawDefault); err != nil {
		t.Fatal(err)
	}
	if rawDefault != "{}" {
		t.Fatalf("default egress_profile_json = %q, want {} for runtime_v3 byte parity", rawDefault)
	}
	// Enable AllowTranslatedClients without an egress override, then with one, then disable.
	steps := []struct {
		allow   bool
		profile egressprofile.ProfileRevision
	}{
		{allow: true},
		{allow: true, profile: egressprofile.Direct()},
		{allow: false, profile: egressprofile.Direct()},
		{allow: false},
	}
	for index, step := range steps {
		expected := uint64(index + 1)
		account.AllowTranslatedClients = step.allow
		account.EgressProfile = step.profile
		account.SettingsRevision = expected + 1
		if result, err := store.ProviderAccountRepository().WriteSettings(ctx, expected, account); err != nil || result.Outcome != provideraccount.CommitCommitted {
			t.Fatalf("step %d write settings: %+v %v", index, result, err)
		}
		if err := store.Shutdown(ctx); err != nil {
			t.Fatal(err)
		}
		store = open()
		loaded, exists, err := store.ProviderAccountRepository().Load(ctx, account.ID)
		if err != nil || !exists || loaded != account {
			t.Fatalf("step %d reload mismatch: got %+v, want %+v (err=%v)", index, loaded, account, err)
		}
	}
	var rawCleared string
	if err := store.database.QueryRowContext(ctx, `SELECT egress_profile_json FROM provider_accounts WHERE account_id=?`, account.ID.String()).Scan(&rawCleared); err != nil {
		t.Fatal(err)
	}
	if rawCleared != "{}" {
		t.Fatalf("cleared egress_profile_json = %q, want {}", rawCleared)
	}
	if err := store.Shutdown(ctx); err != nil {
		t.Fatal(err)
	}
}
