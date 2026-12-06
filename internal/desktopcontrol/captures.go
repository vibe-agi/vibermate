package desktopcontrol

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"sort"
	"strconv"
	"time"

	"github.com/vibe-agi/vibermate/internal/activity"
	"github.com/vibe-agi/vibermate/internal/captureassignment"
	"github.com/vibe-agi/vibermate/internal/capturecontrol"
	"github.com/vibe-agi/vibermate/internal/captureidentity"
	"github.com/vibe-agi/vibermate/internal/capturerun"
	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/manualcapture"
)

type CaptureListResponse struct {
	Items      []CaptureResponse `json:"items"`
	NextCursor string            `json:"nextCursor,omitempty"`
}

const (
	captureListDefaultLimit = 50
	captureListMaximumLimit = 199
	captureCursorVersion    = 2
	maximumCaptureCursor    = 512
	// captureEnvironmentLookupTimeout bounds the routing-set annotation of one
	// page. A slower assignment read drops the annotation, never the page.
	captureEnvironmentLookupTimeout = 2 * time.Second
)

type captureCursorDocument struct {
	Version              int                  `json:"v"`
	Running              bool                 `json:"running"`
	ActivityAtUnixMillis int64                `json:"activityAtUnixMillis"`
	Kind                 captureidentity.Kind `json:"kind"`
	ID                   string               `json:"id"`
}

type CaptureResponse struct {
	Key           string                 `json:"key"`
	ID            string                 `json:"id"`
	Kind          captureidentity.Kind   `json:"kind"`
	DisplayName   string                 `json:"displayName"`
	State         string                 `json:"state"`
	Observation   string                 `json:"observation"`
	CreatedAt     time.Time              `json:"createdAt"`
	UpdatedAt     time.Time              `json:"updatedAt"`
	ActivityAt    time.Time              `json:"activityAt"`
	Transport     string                 `json:"transport,omitempty"`
	ManagedRun    *ManagedRunResponse    `json:"managedRun,omitempty"`
	ManualCapture *ManualCaptureResponse `json:"manualCapture,omitempty"`
	// Environment is the routing set the Capture currently uses. Only the list
	// fills it, and it is omitted when there is no assignment or it could not
	// be read.
	Environment *CaptureEnvironmentResponse `json:"environment,omitempty"`
	// Summary carries compact request outcome counts for the session list so
	// rows can show attention cues without per-row requests. Omitted when the
	// capture has no observed requests or counts could not be read.
	Summary *activity.CaptureActivitySummary `json:"summary,omitempty"`
}

// CaptureEnvironmentResponse names the Environment revision a Capture's
// current assignment points at, not the revision it launched with.
type CaptureEnvironmentResponse struct {
	ID       environment.EnvironmentID `json:"id"`
	Revision environment.Revision      `json:"revision"`
}

type ManagedRunResponse struct {
	ExecutableLabel             string                            `json:"executableLabel"`
	CWD                         string                            `json:"cwd"`
	CanonicalExecutablePath     string                            `json:"canonicalExecutablePath"`
	LocalUserLabel              string                            `json:"localUserLabel,omitempty"`
	HomeDirectory               string                            `json:"homeDirectory,omitempty"`
	OperatingSystem             string                            `json:"operatingSystem,omitempty"`
	OperatingSystemVersion      string                            `json:"operatingSystemVersion,omitempty"`
	Architecture                string                            `json:"architecture,omitempty"`
	TimeZone                    string                            `json:"timeZone,omitempty"`
	MachineID                   string                            `json:"machineId,omitempty"`
	MachineRegistrationRevision uint64                            `json:"machineRegistrationRevision,omitempty"`
	WorkspaceID                 string                            `json:"workspaceId,omitempty"`
	WorkspaceLabel              string                            `json:"workspaceLabel,omitempty"`
	WorkspaceEvidence           string                            `json:"workspaceEvidence,omitempty"`
	WorkspaceDerivationRevision uint64                            `json:"workspaceDerivationRevision,omitempty"`
	ProcessID                   int                               `json:"processId,omitempty"`
	Recognition                 string                            `json:"recognition"`
	ClientAdapter               *capturecontrol.ClientAdapterView `json:"clientAdapter,omitempty"`
	ExpiresAt                   time.Time                         `json:"expiresAt"`
	FirstObservedAt             *time.Time                        `json:"firstObservedAt,omitempty"`
}

type ManualCaptureResponse struct {
	ClientClass        manualcapture.ClientClass        `json:"clientClass"`
	Lifetime           manualcapture.Lifetime           `json:"lifetime"`
	CredentialRevision manualcapture.CredentialRevision `json:"credentialRevision"`
	ExpiresAt          *time.Time                       `json:"expiresAt,omitempty"`
	LastObservedAt     *time.Time                       `json:"lastObservedAt,omitempty"`
}

type CaptureAssignmentResponse struct {
	CaptureKey                string                     `json:"captureKey"`
	CaptureID                 string                     `json:"captureId"`
	CaptureKind               captureidentity.Kind       `json:"captureKind"`
	EnvironmentID             environment.EnvironmentID  `json:"environmentId"`
	EnvironmentRevision       environment.Revision       `json:"environmentRevision"`
	EnvironmentDigest         string                     `json:"environmentDigest"`
	LaunchEnvironmentRevision environment.Revision       `json:"launchEnvironmentRevision"`
	LaunchEnvironmentDigest   string                     `json:"launchEnvironmentDigest"`
	Revision                  captureassignment.Revision `json:"revision"`
	Source                    captureassignment.Source   `json:"source"`
	UpdatedAt                 time.Time                  `json:"updatedAt"`
}

func captureRunResponseOf(view capturerun.View) CaptureResponse {
	reference, _ := captureidentity.New(captureidentity.KindManagedRun, view.ID)
	adapter := capturecontrol.CaptureRunViewOf(view).ClientAdapter
	var firstObserved *time.Time
	if !view.FirstObservedAt.IsZero() {
		value := view.FirstObservedAt
		firstObserved = &value
	}
	return CaptureResponse{
		Key: reference.Key(), ID: view.ID, Kind: reference.Kind,
		DisplayName: view.ExecutableLabel, State: string(view.State),
		Observation: string(view.Observation), CreatedAt: view.CreatedAt, UpdatedAt: view.UpdatedAt,
		ActivityAt: view.ActivityTime(),
		ManagedRun: &ManagedRunResponse{
			ExecutableLabel: view.ExecutableLabel, CWD: view.CWD,
			CanonicalExecutablePath:     view.CanonicalExecutablePath,
			LocalUserLabel:              view.LocalUserLabel,
			HomeDirectory:               view.Runtime.HomeDirectory,
			OperatingSystem:             view.Runtime.OperatingSystem,
			OperatingSystemVersion:      view.Runtime.OperatingSystemVersion,
			Architecture:                view.Runtime.Architecture,
			TimeZone:                    view.Runtime.TimeZone,
			MachineID:                   view.MachineID,
			MachineRegistrationRevision: view.MachineRegistrationRevision,
			WorkspaceID:                 view.WorkspaceID, WorkspaceLabel: view.WorkspaceLabel,
			WorkspaceEvidence:           string(view.WorkspaceEvidence),
			WorkspaceDerivationRevision: view.WorkspaceDerivationRevision,
			ProcessID:                   view.ProcessID, Recognition: string(capturerun.NormalizedRecognition(view.Recognition)),
			ClientAdapter: adapter, ExpiresAt: view.ExpiresAt, FirstObservedAt: firstObserved,
		},
	}
}

func manualCaptureResponseOf(view manualcapture.View) CaptureResponse {
	reference, _ := captureidentity.New(captureidentity.KindManualCapture, view.ID)
	return CaptureResponse{
		Key: reference.Key(), ID: view.ID, Kind: reference.Kind,
		DisplayName: view.DisplayName, State: string(view.State), Observation: string(view.Observation),
		CreatedAt: view.CreatedAt, UpdatedAt: view.UpdatedAt,
		ActivityAt: view.ActivityTime(),
		ManualCapture: &ManualCaptureResponse{
			ClientClass: view.ClientClass, Lifetime: view.Lifetime,
			CredentialRevision: view.CredentialRevision, ExpiresAt: view.ExpiresAt,
			LastObservedAt: view.LastObservedAt,
		},
	}
}

func assignmentResponseOf(assignment captureassignment.Assignment) CaptureAssignmentResponse {
	return CaptureAssignmentResponse{
		CaptureKey: assignment.Capture.Key(), CaptureID: assignment.Capture.ID,
		CaptureKind: assignment.Capture.Kind, EnvironmentID: assignment.EnvironmentID,
		EnvironmentRevision:       assignment.EnvironmentRevision,
		EnvironmentDigest:         assignment.EnvironmentDigest.String(),
		LaunchEnvironmentRevision: assignment.LaunchAuthority.InitialEnvironmentRevision(),
		LaunchEnvironmentDigest:   assignment.LaunchAuthority.InitialEnvironmentDigest().String(),
		Revision:                  assignment.Revision, Source: assignment.Source, UpdatedAt: assignment.UpdatedAt,
	}
}

func (handler *Handler) listCaptures(writer http.ResponseWriter, request *http.Request) {
	if handler.captureRuns == nil || handler.manualCaptures == nil {
		writeProblem(writer, http.StatusServiceUnavailable, ReasonCaptureUnavailable)
		return
	}
	for name, entries := range request.URL.Query() {
		if (name != "limit" && name != "cursor") || len(entries) != 1 {
			writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
			return
		}
	}
	limit, err := captureListLimit(request)
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	cursor, err := decodeCaptureCursor(request.URL.Query().Get("cursor"))
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	sourceLimit := limit + 1
	managedRequest := capturerun.PageRequest{Limit: sourceLimit}
	manualRequest := manualcapture.PageRequest{
		Owner: manualcapture.NewLocalOwnerScope(),
		Limit: sourceLimit,
	}
	if cursor != nil {
		managedRequest.Cursor = captureRunCursor(*cursor)
		manualRequest.Cursor = manualCaptureCursor(*cursor)
	}
	managed, err := handler.captureRuns.ListRuns(request.Context(), managedRequest)
	if err != nil {
		writeProblem(writer, http.StatusServiceUnavailable, ReasonCaptureUnavailable)
		return
	}
	manual, err := handler.manualCaptures.List(request.Context(), manualRequest)
	if err != nil {
		writeProblem(writer, http.StatusServiceUnavailable, ReasonCaptureUnavailable)
		return
	}
	items := make([]CaptureResponse, 0, len(managed.Items)+len(manual.Items))
	for _, view := range managed.Items {
		items = append(items, captureRunResponseOf(view))
	}
	for _, view := range manual.Items {
		items = append(items, manualCaptureResponseOf(view))
	}
	sort.Slice(items, func(left, right int) bool {
		return captureResponseLess(items[left], items[right])
	})
	response := CaptureListResponse{Items: items}
	if len(items) > limit {
		response.Items = items[:limit]
		response.NextCursor, err = encodeCaptureCursor(response.Items[limit-1])
		if err != nil {
			writeProblem(writer, http.StatusInternalServerError, ReasonRuntimeUnavailable)
			return
		}
	}
	if err := handler.markACPCaptures(request, response.Items); err != nil {
		writeProblem(writer, http.StatusServiceUnavailable, ReasonCaptureUnavailable)
		return
	}
	handler.markCaptureEnvironments(request.Context(), response.Items)
	handler.markCaptureSummaries(request.Context(), response.Items)
	writeJSON(writer, http.StatusOK, response)
}

type captureActivitySummaryReader interface {
	SummarizeCaptures(context.Context, []captureidentity.Reference) (map[captureidentity.Reference]activity.CaptureActivitySummary, error)
}

// markCaptureSummaries annotates one page with compact per-session request
// counts in a single batched read. Like markCaptureEnvironments, it is best
// effort so a slow or failing observation read never blocks the session list.
func (handler *Handler) markCaptureSummaries(parent context.Context, items []CaptureResponse) {
	reader, ok := handler.activities.(captureActivitySummaryReader)
	if !ok || len(items) == 0 {
		return
	}
	references := make([]captureidentity.Reference, 0, len(items))
	for _, item := range items {
		reference := captureidentity.Reference{Kind: item.Kind, ID: item.ID}
		if reference.Validate() == nil {
			references = append(references, reference)
		}
	}
	if len(references) == 0 {
		return
	}
	ctx, cancel := context.WithTimeout(parent, captureEnvironmentLookupTimeout)
	defer cancel()
	summaries, err := reader.SummarizeCaptures(ctx, references)
	if err != nil {
		return
	}
	for index := range items {
		reference := captureidentity.Reference{Kind: items[index].Kind, ID: items[index].ID}
		summary, exists := summaries[reference]
		if !exists || (summary.Requests == 0 && summary.ApprovalsWaiting == 0) {
			continue
		}
		copySummary := summary
		items[index].Summary = &copySummary
	}
}

// markCaptureEnvironments annotates one page with the Environment each Capture
// currently uses, in a single batched read. It is best effort by design: the
// session list must still render when the assignment store is slow or
// failing, so any lookup error leaves every item without the annotation.
func (handler *Handler) markCaptureEnvironments(parent context.Context, items []CaptureResponse) {
	references := make([]captureidentity.Reference, 0, len(items))
	for _, item := range items {
		reference := captureidentity.Reference{Kind: item.Kind, ID: item.ID}
		if reference.Validate() == nil {
			references = append(references, reference)
		}
	}
	if len(references) == 0 {
		return
	}
	ctx, cancel := context.WithTimeout(parent, captureEnvironmentLookupTimeout)
	defer cancel()
	assignments, err := handler.assignments.ResolveMany(ctx, references)
	if err != nil {
		return
	}
	for index := range items {
		reference := captureidentity.Reference{Kind: items[index].Kind, ID: items[index].ID}
		assignment, exists := assignments[reference]
		if !exists {
			continue
		}
		items[index].Environment = &CaptureEnvironmentResponse{
			ID: assignment.EnvironmentID, Revision: assignment.EnvironmentRevision,
		}
	}
}

func (handler *Handler) markACPCaptures(request *http.Request, items []CaptureResponse) error {
	if handler.acp == nil {
		return nil
	}
	var ids []string
	for _, item := range items {
		if item.ManagedRun != nil {
			ids = append(ids, item.ID)
		}
	}
	markers, err := handler.acp.Markers(request.Context(), ids)
	if err != nil {
		return err
	}
	for index := range items {
		if items[index].ManagedRun != nil && markers[items[index].ID] {
			items[index].Transport = "acp_stdio"
		}
	}
	return nil
}

func captureListLimit(request *http.Request) (int, error) {
	raw := request.URL.Query().Get("limit")
	if raw == "" {
		return captureListDefaultLimit, nil
	}
	limit, err := strconv.Atoi(raw)
	if err != nil || limit <= 0 || limit > captureListMaximumLimit {
		return 0, errors.New("Capture page limit is invalid")
	}
	return limit, nil
}

func captureKindOrder(kind captureidentity.Kind) int {
	if kind == captureidentity.KindManagedRun {
		return 0
	}
	return 1
}

func captureResponseRunning(response CaptureResponse) bool {
	if response.Kind == captureidentity.KindManagedRun {
		return response.State == string(capturerun.StateCreated) ||
			response.State == string(capturerun.StateAttached)
	}
	return response.State == string(manualcapture.StateActive)
}

func captureResponseLess(left, right CaptureResponse) bool {
	leftRunning := captureResponseRunning(left)
	rightRunning := captureResponseRunning(right)
	if leftRunning != rightRunning {
		return leftRunning
	}
	if !left.ActivityAt.Equal(right.ActivityAt) {
		return left.ActivityAt.After(right.ActivityAt)
	}
	leftKind := captureKindOrder(left.Kind)
	rightKind := captureKindOrder(right.Kind)
	if leftKind != rightKind {
		return leftKind < rightKind
	}
	return left.ID < right.ID
}

func encodeCaptureCursor(response CaptureResponse) (string, error) {
	document := captureCursorDocument{
		Version:              captureCursorVersion,
		Running:              captureResponseRunning(response),
		ActivityAtUnixMillis: response.ActivityAt.UnixMilli(),
		Kind:                 response.Kind,
		ID:                   response.ID,
	}
	payload, err := json.Marshal(document)
	if err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(payload), nil
}

func decodeCaptureCursor(raw string) (*captureCursorDocument, error) {
	if raw == "" {
		return nil, nil
	}
	if len(raw) > maximumCaptureCursor {
		return nil, errors.New("Capture cursor is too large")
	}
	payload, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil || base64.RawURLEncoding.EncodeToString(payload) != raw {
		return nil, errors.New("Capture cursor encoding is invalid")
	}
	var document captureCursorDocument
	if json.Unmarshal(payload, &document) != nil {
		return nil, errors.New("Capture cursor document is invalid")
	}
	canonical, err := json.Marshal(document)
	if err != nil || !bytes.Equal(canonical, payload) {
		return nil, errors.New("Capture cursor shape is invalid")
	}
	reference, err := captureidentity.New(document.Kind, document.ID)
	if err != nil || document.Version != captureCursorVersion ||
		document.ActivityAtUnixMillis <= 0 || reference.ID != document.ID {
		return nil, errors.New("Capture cursor authority is invalid")
	}
	return &document, nil
}

func captureRunCursor(cursor captureCursorDocument) *capturerun.PageCursor {
	includeAtActivityAt := captureKindOrder(captureidentity.KindManagedRun) >=
		captureKindOrder(cursor.Kind)
	afterID := ""
	if cursor.Kind == captureidentity.KindManagedRun {
		afterID = cursor.ID
	}
	return &capturerun.PageCursor{
		Running:             cursor.Running,
		ActivityAt:          time.UnixMilli(cursor.ActivityAtUnixMillis).UTC(),
		AfterID:             afterID,
		IncludeAtActivityAt: includeAtActivityAt,
	}
}

func manualCaptureCursor(cursor captureCursorDocument) *manualcapture.PageCursor {
	includeAtActivityAt := captureKindOrder(captureidentity.KindManualCapture) >=
		captureKindOrder(cursor.Kind)
	afterID := ""
	if cursor.Kind == captureidentity.KindManualCapture {
		afterID = cursor.ID
	}
	return &manualcapture.PageCursor{
		Running:             cursor.Running,
		ActivityAt:          time.UnixMilli(cursor.ActivityAtUnixMillis).UTC(),
		AfterID:             afterID,
		IncludeAtActivityAt: includeAtActivityAt,
	}
}

func (handler *Handler) getCapture(writer http.ResponseWriter, request *http.Request) {
	if request.URL.RawQuery != "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	reference, err := captureidentity.ParseKey(request.PathValue("captureKey"))
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	switch reference.Kind {
	case captureidentity.KindManagedRun:
		if handler.captureRuns == nil {
			writeProblem(writer, http.StatusServiceUnavailable, ReasonCaptureUnavailable)
			return
		}
		view, getErr := handler.captureRuns.GetRun(request.Context(), reference.ID)
		if getErr != nil {
			writeCaptureReadError(writer, getErr)
			return
		}
		items := []CaptureResponse{captureRunResponseOf(view)}
		if err := handler.markACPCaptures(request, items); err != nil {
			writeProblem(writer, http.StatusServiceUnavailable, ReasonCaptureUnavailable)
			return
		}
		writeJSON(writer, http.StatusOK, items[0])
	case captureidentity.KindManualCapture:
		if handler.manualCaptures == nil {
			writeProblem(writer, http.StatusServiceUnavailable, ReasonCaptureUnavailable)
			return
		}
		id, parseErr := manualcapture.ParseID(reference.ID)
		if parseErr != nil {
			writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
			return
		}
		view, getErr := handler.manualCaptures.Get(request.Context(), manualcapture.NewLocalOwnerScope(), id)
		if getErr != nil {
			writeCaptureReadError(writer, getErr)
			return
		}
		writeJSON(writer, http.StatusOK, manualCaptureResponseOf(view))
	}
}

func (handler *Handler) getCaptureEnvironmentAssignment(writer http.ResponseWriter, request *http.Request) {
	if request.URL.RawQuery != "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	reference, err := captureidentity.ParseKey(request.PathValue("captureKey"))
	if err != nil {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	assignment, err := handler.assignments.Resolve(request.Context(), reference)
	if err != nil {
		spec := classifyAssignmentError(err)
		writeProblem(writer, spec.status, spec.reason)
		return
	}
	writer.Header().Set("ETag", strconv.Quote("revision-"+strconv.FormatUint(uint64(assignment.Revision), 10)))
	writeJSON(writer, http.StatusOK, assignmentResponseOf(assignment))
}

func (handler *Handler) applyLatestCaptureEnvironment(writer http.ResponseWriter, request *http.Request) {
	expected, key, headerErr := mutationHeaders(request)
	reference, referenceErr := captureidentity.ParseKey(request.PathValue("captureKey"))
	if headerErr != nil || referenceErr != nil || expected == 0 ||
		expected >= uint64(captureassignment.MaxRevision) || request.URL.RawQuery != "" {
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
		return
	}
	fingerprint := sha256.Sum256(bytes.Join([][]byte{
		[]byte(request.Method), []byte(request.URL.Path), []byte(strconv.FormatUint(expected, 10)),
	}, []byte{0}))
	response, err := handler.idempotent.execute(request.Context(), key, fingerprint, func() cachedResponse {
		assignment, applyErr := handler.assignments.ApplyLatest(
			request.Context(), reference, captureassignment.Revision(expected),
		)
		if applyErr != nil {
			return problemResponse(classifyAssignmentError(applyErr))
		}
		return jsonResponse(http.StatusOK, assignmentResponseOf(assignment))
	})
	if err != nil {
		writeProblem(writer, http.StatusConflict, ReasonRevisionConflict)
		return
	}
	writeCached(writer, response)
}

func writeCaptureReadError(writer http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, capturerun.ErrNotFound), errors.Is(err, manualcapture.ErrNotFound):
		writeProblem(writer, http.StatusNotFound, ReasonCaptureNotFound)
	case errors.Is(err, capturerun.ErrInvalidRequest), errors.Is(err, manualcapture.ErrInvalidCommand):
		writeProblem(writer, http.StatusUnprocessableEntity, ReasonInvalidRequest)
	default:
		writeProblem(writer, http.StatusServiceUnavailable, ReasonCaptureUnavailable)
	}
}

func classifyAssignmentError(err error) problemSpec {
	switch {
	case errors.Is(err, captureassignment.ErrAssignmentNotFound):
		return problemSpec{status: http.StatusNotFound, reason: ReasonCaptureAssignmentNotFound}
	case errors.Is(err, captureassignment.ErrInvalidAssignment):
		return problemSpec{status: http.StatusUnprocessableEntity, reason: ReasonInvalidRequest}
	case errors.Is(err, captureassignment.ErrAssignmentConflict):
		return problemSpec{status: http.StatusConflict, reason: ReasonRevisionConflict}
	case errors.Is(err, captureassignment.ErrAssignmentIncompatible):
		return problemSpec{status: http.StatusConflict, reason: ReasonEnvironmentUnavailable}
	case errors.Is(err, environment.ErrEnvironmentNotFound):
		return problemSpec{status: http.StatusNotFound, reason: ReasonEnvironmentNotFound}
	case errors.Is(err, environment.ErrEnvironmentDisabled):
		return problemSpec{status: http.StatusConflict, reason: ReasonEnvironmentUnavailable}
	default:
		return problemSpec{status: http.StatusServiceUnavailable, reason: ReasonCaptureUnavailable}
	}
}
