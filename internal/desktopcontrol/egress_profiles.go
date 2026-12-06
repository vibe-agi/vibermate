package desktopcontrol

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"time"

	"github.com/vibe-agi/vibermate/internal/egressnetwork"
	"github.com/vibe-agi/vibermate/internal/egressprofile"
	"github.com/vibe-agi/vibermate/internal/productruntime"
	"github.com/vibe-agi/vibermate/internal/resourcedeletion"
	"github.com/vibe-agi/vibermate/internal/vlesscore"
	"github.com/vibe-agi/vibermate/internal/vlessprofile"
)

// EgressTester runs bounded TCP+TLS handshake probes through a saved or
// unsaved exit without sending request content or credentials.
type EgressTester interface {
	TestEgress(context.Context, productruntime.EgressTestRequest) (productruntime.EgressTestResult, error)
}

type EgressTestResponse struct {
	OK            bool   `json:"ok"`
	LatencyMs     int64  `json:"latencyMs,omitempty"`
	ErrorClass    string `json:"errorClass,omitempty"`
	ProxyEndpoint string `json:"proxyEndpoint,omitempty"`
}

type EgressProfileResponse struct {
	ID          string               `json:"id"`
	Revision    uint64               `json:"revision"`
	DisplayName string               `json:"displayName"`
	Policy      egressnetwork.Policy `json:"policy"`
	PublishedAt string               `json:"publishedAt"`
}

type EgressProfileListResponse struct {
	Items []EgressProfileResponse `json:"items"`
}

type egressProfileInput struct {
	DisplayName string               `json:"displayName"`
	Policy      egressnetwork.Policy `json:"policy"`
}

type vlessProfileInput struct {
	ID            string                       `json:"id"`
	DisplayName   string                       `json:"displayName"`
	URI           string                       `json:"uri"`
	TLS           json.RawMessage              `json:"tls"`
	Resolver      egressnetwork.ResolverPolicy `json:"resolver"`
	DirectDomains egressnetwork.DirectDomains  `json:"directDomains"`
}

// Private wire input is explicit because core TLSOptions redacts JSON.
type vlessTLSInput struct {
	Mode  vlesscore.TrustMode `json:"mode"`
	CAPEM string              `json:"caPem"`
}

func (vlessProfileInput) String() string   { return "desktopcontrol.vlessProfileInput{redacted}" }
func (vlessProfileInput) GoString() string { return "desktopcontrol.vlessProfileInput{redacted}" }
func (vlessTLSInput) String() string       { return "desktopcontrol.vlessTLSInput{redacted}" }
func (vlessTLSInput) GoString() string     { return "desktopcontrol.vlessTLSInput{redacted}" }

func (handler *Handler) importVLESSProfile(writer http.ResponseWriter, request *http.Request) {
	expected, key, headerErr := mutationHeaders(request)
	body, bodyErr := readJSONBody(request)
	defer clear(body)
	var input vlessProfileInput
	var tlsInput vlessTLSInput
	var tlsOptions *vlesscore.TLSOptions
	defer func() {
		input.URI = ""
		clear(input.TLS)
		input.TLS = nil
		tlsInput = vlessTLSInput{}
		tlsOptions = nil
	}()
	decodeErr := bodyErr
	if decodeErr == nil {
		decodeErr = decodeStrictJSON(body, &input)
	}
	if decodeErr == nil && len(input.TLS) != 0 {
		decodeErr = decodeStrictJSON(input.TLS, &tlsInput)
		if decodeErr == nil {
			options := vlesscore.TLSOptions{Mode: tlsInput.Mode, CAPEM: tlsInput.CAPEM}
			decodeErr = options.Validate()
			tlsOptions = &options
		}
	}
	id, idErr := egressprofile.NewID(input.ID)
	if headerErr != nil || decodeErr != nil || idErr != nil || request.URL.RawQuery != "" || expected > uint64(egressprofile.MaxRevision) {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	fingerprint := codeLibraryFingerprint(request, expected, body)
	response, err := handler.idempotent.execute(request.Context(), key, fingerprint, func() cachedResponse {
		profile, importErr := handler.vlessProfiles.Import(request.Context(), vlessprofile.ImportCommand{ID: id, ExpectedRevision: egressprofile.Revision(expected), DisplayName: input.DisplayName, URI: input.URI, TLS: tlsOptions, Resolver: input.Resolver, DirectDomains: input.DirectDomains})
		input.URI = ""
		clear(input.TLS)
		input.TLS = nil
		tlsInput = vlessTLSInput{}
		tlsOptions = nil
		if importErr != nil {
			if errors.Is(importErr, vlessprofile.ErrInvalidURI) {
				return problemResponse(problemSpec{status: http.StatusUnprocessableEntity, reason: ReasonInvalidRequest, detail: "VLESS import requires raw/TCP, TLS or REALITY, and none encryption; REALITY requires Vision and TLS requires valid trust settings."})
			}
			if errors.Is(importErr, vlessprofile.ErrUnavailable) {
				return problemResponse(problemSpec{status: http.StatusServiceUnavailable, reason: ReasonEgressProfileUnavailable})
			}
			return problemResponse(classifyEgressProfileError(importErr))
		}
		return jsonResponse(http.StatusOK, egressProfileResponseOf(profile))
	})
	if err != nil {
		writeProblem(writer, http.StatusConflict, ReasonEgressProfileConflict)
		return
	}
	writeCached(writer, response)
}

func (handler *Handler) getVLESSSettings(writer http.ResponseWriter, request *http.Request) {
	id, idErr := egressprofile.NewID(request.PathValue("egressId"))
	revision, revisionErr := strconv.ParseUint(request.PathValue("egressRevision"), 10, 64)
	if idErr != nil || revisionErr != nil || revision == 0 || revision > uint64(egressprofile.MaxRevision) || request.URL.RawQuery != "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	description, err := handler.vlessProfiles.Describe(request.Context(), id, egressprofile.Revision(revision))
	if err != nil {
		spec := classifyEgressProfileError(err)
		writeProblem(writer, spec.status, spec.reason)
		return
	}
	writeJSON(writer, http.StatusOK, description)
}

func (handler *Handler) listEgressProfiles(writer http.ResponseWriter, request *http.Request) {
	if request.URL.RawQuery != "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	profiles, err := handler.egressProfiles.List(request.Context())
	if err != nil {
		writeProblem(writer, http.StatusServiceUnavailable, ReasonEgressProfileUnavailable)
		return
	}
	response := EgressProfileListResponse{Items: make([]EgressProfileResponse, len(profiles))}
	for index, profile := range profiles {
		response.Items[index] = egressProfileResponseOf(profile)
	}
	writeJSON(writer, http.StatusOK, response)
}

func (handler *Handler) publishEgressProfile(writer http.ResponseWriter, request *http.Request) {
	expected, key, headerErr := mutationHeaders(request)
	body, bodyErr := readJSONBody(request)
	var input egressProfileInput
	decodeErr := bodyErr
	if decodeErr == nil {
		decodeErr = decodeStrictJSON(body, &input)
	}
	id, idErr := egressprofile.NewID(request.PathValue("egressId"))
	if headerErr != nil || decodeErr != nil || idErr != nil || request.URL.RawQuery != "" ||
		expected > uint64(egressprofile.MaxRevision) {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	fingerprint := codeLibraryFingerprint(request, expected, body)
	response, err := handler.idempotent.execute(request.Context(), key, fingerprint, func() cachedResponse {
		profile, publishErr := handler.egressProfiles.Publish(
			request.Context(),
			egressprofile.PublishCommand{
				ID: id, ExpectedRevision: egressprofile.Revision(expected),
				DisplayName: input.DisplayName, Policy: input.Policy,
			},
		)
		if publishErr != nil {
			return problemResponse(classifyEgressProfileError(publishErr))
		}
		return jsonResponse(http.StatusOK, egressProfileResponseOf(profile))
	})
	if err != nil {
		writeProblem(writer, http.StatusConflict, ReasonEgressProfileConflict)
		return
	}
	writeCached(writer, response)
}

func (handler *Handler) getEgressProfileRevision(writer http.ResponseWriter, request *http.Request) {
	if request.URL.RawQuery != "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	id, idErr := egressprofile.NewID(request.PathValue("egressId"))
	revision, revisionErr := strconv.ParseUint(request.PathValue("egressRevision"), 10, 64)
	if idErr != nil || revisionErr != nil || revision == 0 ||
		revision > uint64(egressprofile.MaxRevision) {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	profile, err := handler.egressProfiles.GetRevision(
		request.Context(), id, egressprofile.Revision(revision),
	)
	if err != nil {
		spec := classifyEgressProfileError(err)
		writeProblem(writer, spec.status, spec.reason)
		return
	}
	writeJSON(writer, http.StatusOK, egressProfileResponseOf(profile))
}

func (handler *Handler) deleteEgressProfile(writer http.ResponseWriter, request *http.Request) {
	if handler.egressProfiles == nil || handler.environments == nil {
		writeProblem(writer, http.StatusServiceUnavailable, ReasonRuntimeUnavailable)
		return
	}
	id, idErr := egressprofile.NewID(request.PathValue("egressId"))
	expected, key, headerErr := mutationHeaders(request)
	if idErr != nil || id == egressprofile.DirectID || headerErr != nil ||
		expected == 0 || expected > uint64(egressprofile.MaxRevision) ||
		!emptyBody(request.Body) || request.URL.RawQuery != "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	handler.respondToDeletion(writer, request, key, expected, func() cachedResponse {
		holders, err := handler.egressProfileHolders(request.Context(), id)
		if err != nil {
			return problemResponse(problemSpec{status: http.StatusServiceUnavailable, reason: ReasonEgressProfileUnavailable})
		}
		if len(holders) > 0 {
			refused, refuseErr := resourcedeletion.Refused(holders)
			if refuseErr != nil {
				return problemResponse(problemSpec{status: http.StatusInternalServerError, reason: ReasonRuntimeUnavailable})
			}
			return jsonResponse(http.StatusOK, deletionResponseOf(refused, nil))
		}
		if err := handler.egressProfiles.Archive(request.Context(), id, egressprofile.Revision(expected)); err != nil {
			return problemResponse(classifyEgressProfileError(err))
		}
		return jsonResponse(http.StatusOK, deletionResponseOf(resourcedeletion.Completed(), nil))
	})
}

func (handler *Handler) egressProfileHolders(
	ctx context.Context,
	id egressprofile.ID,
) ([]resourcedeletion.Holder, error) {
	holders := make([]resourcedeletion.Holder, 0)
	if handler.egressDefaults != nil {
		setting, err := handler.egressDefaults.GetDefault(ctx)
		if err != nil {
			return nil, err
		}
		if setting.Profile != nil && setting.Profile.ID == id {
			holders = append(holders, resourcedeletion.Holder{
				Kind:  resourcedeletion.KindDefaultExit,
				ID:    "egress-default",
				Label: "Default exit",
			})
		}
	}
	snapshots, err := handler.environments.List(ctx)
	if err != nil {
		return nil, err
	}
	for _, snapshot := range snapshots {
		aggregate := snapshot.Aggregate()
		for _, clientEndpoint := range aggregate.ClientEndpoints {
			for _, plan := range clientEndpoint.ProtocolPlans {
				if profile, ok := plan.EgressProfile.ExplicitProfile(); ok && profile.ID == id {
					holders = append(holders, resourcedeletion.Holder{
						Kind:   resourcedeletion.KindEnvironmentRoute,
						ID:     aggregate.ID.String() + "/" + string(plan.ID),
						Label:  aggregate.Name,
						Detail: clientEndpoint.ClientOrigin.Host(),
					})
				}
			}
		}
		if aggregate.ClientToolAccess != nil && aggregate.ClientToolAccess.Route != nil {
			route := aggregate.ClientToolAccess.Route
			if profile, ok := route.EgressProfile.ExplicitProfile(); ok && profile.ID == id {
				holders = append(holders, resourcedeletion.Holder{
					Kind:   resourcedeletion.KindEnvironmentRoute,
					ID:     aggregate.ID.String() + "/" + route.ID.String(),
					Label:  aggregate.Name,
					Detail: route.TargetOrigin.Host(),
				})
			}
		}
	}
	if handler.accounts != nil {
		accounts, err := handler.accounts.List(ctx)
		if err != nil {
			return nil, err
		}
		for _, view := range accounts {
			if view.Account.EgressProfile.ID == id {
				holders = append(holders, resourcedeletion.Holder{
					Kind:  resourcedeletion.KindProviderAccount,
					ID:    view.Account.ID.String(),
					Label: view.Account.DisplayName,
				})
			}
		}
	}
	return holders, nil
}

type egressTestVLESSInput struct {
	EgressID         string                       `json:"egressId,omitempty"`
	ExpectedRevision uint64                       `json:"expectedRevision,omitempty"`
	URI              string                       `json:"uri,omitempty"`
	TLS              json.RawMessage              `json:"tls,omitempty"`
	Resolver         egressnetwork.ResolverPolicy `json:"resolver"`
	DirectDomains    egressnetwork.DirectDomains  `json:"directDomains,omitempty"`
}

func (egressTestVLESSInput) String() string   { return "desktopcontrol.egressTestVLESSInput{redacted}" }
func (egressTestVLESSInput) GoString() string { return "desktopcontrol.egressTestVLESSInput{redacted}" }

type egressTestInput struct {
	EgressID string                `json:"egressId,omitempty"`
	Revision uint64                `json:"revision,omitempty"`
	Policy   *egressnetwork.Policy `json:"policy,omitempty"`
	VLESS    *egressTestVLESSInput `json:"vless,omitempty"`
}

func (egressTestInput) String() string   { return "desktopcontrol.egressTestInput{redacted}" }
func (egressTestInput) GoString() string { return "desktopcontrol.egressTestInput{redacted}" }

func (handler *Handler) testEgressProfile(writer http.ResponseWriter, request *http.Request) {
	writer.Header().Set("Cache-Control", "no-store")
	if handler.egressTester == nil {
		writeProblem(writer, http.StatusServiceUnavailable, ReasonEgressProfileUnavailable)
		return
	}
	if request.URL.RawQuery != "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	body, bodyErr := readJSONBody(request)
	defer clear(body)
	var input egressTestInput
	var tlsInput vlessTLSInput
	defer func() {
		if input.VLESS != nil {
			input.VLESS.URI = ""
			clear(input.VLESS.TLS)
			input.VLESS.TLS = nil
		}
		tlsInput = vlessTLSInput{}
	}()
	if bodyErr != nil || decodeStrictJSON(body, &input) != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	modes := 0
	if input.EgressID != "" {
		modes++
	}
	if input.Policy != nil {
		modes++
	}
	if input.VLESS != nil {
		modes++
	}
	if modes != 1 {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	var req productruntime.EgressTestRequest
	switch {
	case input.EgressID != "":
		id, err := egressprofile.NewID(input.EgressID)
		if err != nil || input.Revision > uint64(egressprofile.MaxRevision) {
			writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
			return
		}
		req.EgressID = id
		req.Revision = egressprofile.Revision(input.Revision)
	case input.Policy != nil:
		normalized, err := input.Policy.Normalize()
		if err != nil || normalized.Proxy.Kind == egressnetwork.ProxyVLESS {
			writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
			return
		}
		req.Policy = &normalized
	case input.VLESS != nil:
		var tlsOptions *vlesscore.TLSOptions
		if len(input.VLESS.TLS) != 0 {
			if decodeStrictJSON(input.VLESS.TLS, &tlsInput) != nil {
				writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
				return
			}
			opts := vlesscore.TLSOptions{Mode: tlsInput.Mode, CAPEM: tlsInput.CAPEM}
			if opts.Validate() != nil {
				writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
				return
			}
			tlsOptions = &opts
		}
		var id egressprofile.ID
		if input.VLESS.EgressID != "" {
			parsedID, err := egressprofile.NewID(input.VLESS.EgressID)
			if err != nil {
				writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
				return
			}
			id = parsedID
		}
		if input.VLESS.ExpectedRevision > uint64(egressprofile.MaxRevision) {
			writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
			return
		}
		req.VLESS = &vlessprofile.ImportCommand{
			ID:               id,
			ExpectedRevision: egressprofile.Revision(input.VLESS.ExpectedRevision),
			URI:              input.VLESS.URI,
			TLS:              tlsOptions,
			Resolver:         input.VLESS.Resolver,
			DirectDomains:    input.VLESS.DirectDomains,
		}
	}
	result, err := handler.egressTester.TestEgress(request.Context(), req)
	if req.VLESS != nil {
		req.VLESS.URI = ""
		req.VLESS.TLS = nil
	}
	if err != nil {
		if errors.Is(err, vlessprofile.ErrInvalidURI) {
			writeCached(writer, problemResponse(problemSpec{status: http.StatusUnprocessableEntity, reason: ReasonInvalidRequest, detail: "VLESS import requires raw/TCP, TLS or REALITY, and none encryption; REALITY requires Vision and TLS requires valid trust settings."}))
			return
		}
		spec := classifyEgressProfileError(err)
		writeProblem(writer, spec.status, spec.reason)
		return
	}
	writeJSON(writer, http.StatusOK, EgressTestResponse{
		OK:            result.OK,
		LatencyMs:     result.LatencyMs,
		ErrorClass:    result.ErrorClass,
		ProxyEndpoint: result.ProxyEndpoint,
	})
}

func egressProfileResponseOf(profile egressprofile.ProfileRevision) EgressProfileResponse {
	return EgressProfileResponse{
		ID: profile.ID.String(), Revision: uint64(profile.Revision),
		DisplayName: profile.DisplayName, Policy: profile.Policy,
		PublishedAt: profile.PublishedAt.Format(time.RFC3339Nano),
	}
}

func classifyEgressProfileError(err error) problemSpec {
	switch {
	case errors.Is(err, egressprofile.ErrInvalidProfile):
		return problemSpec{status: http.StatusUnprocessableEntity, reason: ReasonInvalidRequest}
	case errors.Is(err, egressprofile.ErrProfileNotFound):
		return problemSpec{status: http.StatusNotFound, reason: ReasonEgressProfileNotFound}
	case errors.Is(err, egressprofile.ErrRevisionConflict):
		return problemSpec{status: http.StatusConflict, reason: ReasonEgressProfileConflict}
	default:
		return problemSpec{status: http.StatusServiceUnavailable, reason: ReasonEgressProfileUnavailable}
	}
}
