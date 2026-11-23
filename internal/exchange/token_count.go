package exchange

import (
	"context"
	"errors"
	"slices"

	"github.com/vibe-agi/vibermate/internal/environment"
	"github.com/vibe-agi/vibermate/internal/operationcatalog"
	"github.com/vibe-agi/vibermate/internal/protocolcore"
	"github.com/vibe-agi/vibermate/internal/protocolpath"
	"github.com/vibe-agi/vibermate/internal/protocolspec"
	"github.com/vibe-agi/vibermate/internal/providerauth"
)

// InputTokenEstimator answers a client's token-count request on this machine
// (design 10). On a translated route there is no upstream endpoint that
// counts tokens in the client's sense, so the count comes from the provider
// side's own plan of the body it would send. Nothing is sent, no credential
// is leased and nothing is recorded.
type InputTokenEstimator interface {
	// EstimatesInputTokens decides from the frozen plan alone, before any
	// body is read, whether a token count on it is answered locally.
	EstimatesInputTokens(environment.RequestPlan) bool
	// EstimateInputTokens counts the input tokens of one token-count
	// request on a plan EstimatesInputTokens accepts.
	EstimateInputTokens(context.Context, ClientRequest) (int, error)
}

var _ InputTokenEstimator = (*Pipeline)(nil)

// tokenCountDecoder is a client side's count-tokens decoder, found on a
// composed path's client side by type assertion. It decodes a token-count
// body, which carries no max_tokens, into the request the provider side
// would plan.
type tokenCountDecoder interface {
	DecodeCountTokensRequest([]byte) (protocolcore.Request, protocolcore.TranslationReport, error)
}

// errTokenCountNotLocal refuses a plan whose token counts are not answered
// on this machine: an Original Destination, a same-dialect route, or a path
// that does not count input tokens. Those keep the loopback's refusal.
var errTokenCountNotLocal = errors.New("this route does not answer token counts locally")

// EstimatesInputTokens accepts an upstream destination whose codec plan
// crosses dialects, whose composed path counts input tokens, whose client
// side decodes token-count requests, and which the stage-1 boundary does not
// refuse. A path built with New, the Anthropic to Chat path among them, is
// not accepted.
func (pipeline *Pipeline) EstimatesInputTokens(plan environment.RequestPlan) bool {
	_, _, _, err := pipeline.tokenCountRoute(plan)
	return err == nil
}

// EstimateInputTokens decodes a token-count request with the client side's
// count-tokens decoder, applies the route's model mapping, builds the
// ProviderContext a request on the route would be encoded for, and counts
// what the provider side would send. It acquires no credential and opens no
// connection.
func (pipeline *Pipeline) EstimateInputTokens(ctx context.Context, request ClientRequest) (int, error) {
	if pipeline == nil || pipeline.protocolPaths == nil || ctx == nil {
		return 0, errors.New("Exchange token count is unavailable")
	}
	if err := ctx.Err(); err != nil {
		return 0, err
	}
	if err := request.validate(); err != nil {
		return 0, newFailure(ReasonInvalidExchangeRequest, request.exchangeID, 0, err)
	}
	if err := validateTokenCountOperation(request.plan, request.operation, request.replayClass); err != nil {
		return 0, newFailure(ReasonEnvironmentPlanInvalid, request.exchangeID, 0, err)
	}
	selection, path, decoder, err := pipeline.tokenCountRoute(request.plan)
	if err != nil {
		return 0, newFailure(ReasonEnvironmentPlanInvalid, request.exchangeID, 0, err)
	}
	if pipeline.bodyAdmission != nil {
		if err := pipeline.bodyAdmission.CheckPlan(request.plan); err != nil {
			return 0, err
		}
		if request.bodyLease != nil {
			if err := request.bodyLease.checkPlan(request.plan); err != nil {
				return 0, err
			}
		}
	}
	body, err := logicalClientRequestBody(request)
	if err != nil {
		return 0, newFailure(ReasonInvalidExchangeRequest, request.exchangeID, 0, err)
	}
	decoded, _, err := decoder.DecodeCountTokensRequest(body)
	if err != nil {
		reason := ReasonInvalidExchangeRequest
		if protocolcore.ReasonOf(err) == protocolcore.ReasonUnsupportedClientInput {
			reason = ReasonUnsupportedClientInput
		}
		failure := newFailure(reason, request.exchangeID, 0, err)
		failure.ClientField = classifyClientRequestField(body, err)
		return 0, failure
	}
	decoded = mergeClientProtocolEvidence(decoded, request.ClientProtocolEvidence())
	if pipeline.bodyAdmission != nil {
		if err := protocolcore.ValidateRequestWithin(decoded, pipeline.bodyAdmission.policy.Content.Semantic); err != nil {
			return 0, newFailure(ReasonInvalidExchangeRequest, request.exchangeID, 0, err)
		}
	}
	if model, mapped := selection.mappedModel(decoded.RequestedModel); mapped {
		if pipeline.bodyAdmission != nil {
			decoded, err = protocolcore.WithEffectiveModelWithin(decoded, model, pipeline.bodyAdmission.policy.Content.Semantic)
		} else {
			decoded, err = decoded.WithEffectiveModel(model)
		}
		if err != nil {
			return 0, newFailure(ReasonInvalidExchangeRequest, request.exchangeID, 0, err)
		}
	}
	// Input the provider side could not carry is refused as the request
	// itself would be; a count of it would describe nothing that is sent.
	if err := admitProviderRequest(request.exchangeID, path, decoded); err != nil {
		return 0, err
	}
	mode, accountID, err := selection.tokenCountCredential()
	if err != nil {
		return 0, newFailure(ReasonEnvironmentPlanInvalid, request.exchangeID, 0, err)
	}
	tokens, err := path.CountInputTokens(
		pipeline.providerContext(path, selection.targetRef, selection.target.Origin(), mode, accountID),
		decoded,
	)
	if err != nil {
		return 0, newProviderRequestFailure(request.exchangeID, err)
	}
	return tokens, nil
}

// tokenCountRoute selects the frozen route's path for a token count. The
// path serves the codec plan's semantic operations, not the token-count
// operation itself, so it is selected by one of the plan's own operations,
// which ValidatePlan requires the path to serve.
func (pipeline *Pipeline) tokenCountRoute(
	plan environment.RequestPlan,
) (frozenSelection, *protocolpath.Path, tokenCountDecoder, error) {
	if pipeline == nil || pipeline.protocolPaths == nil {
		return frozenSelection{}, nil, nil, errors.New("Exchange token count is unavailable")
	}
	selection, err := selectFrozenPlan(plan)
	if err != nil {
		return frozenSelection{}, nil, nil, err
	}
	codecPlan := selection.codecPlan
	operations := codecPlan.ClientOperations()
	if selection.original || codecPlan.ClientDialect() == codecPlan.ProviderDialect() || len(operations) == 0 {
		return frozenSelection{}, nil, nil, errTokenCountNotLocal
	}
	path, err := pipeline.protocolPaths.Select(codecPlan, operations[0].ID())
	if err != nil {
		return frozenSelection{}, nil, nil, err
	}
	decoder, decodes := path.Client().(tokenCountDecoder)
	if !path.CountsInputTokens() || !decodes {
		return frozenSelection{}, nil, nil, errTokenCountNotLocal
	}
	if err := checkTranslatedTarget(selection, path); err != nil {
		return frozenSelection{}, nil, nil, err
	}
	return selection, path, decoder, nil
}

// validateTokenCountOperation is validateClientOperation's check for the
// token-count operation, which is auxiliary rather than semantic and is not
// one of the codec plan's operations.
func validateTokenCountOperation(
	plan environment.RequestPlan,
	evidence ClientOperationEvidence,
	replayClass ReplayClass,
) error {
	selected := plan.Operation()
	if selected.ID().String() != operationcatalog.AnthropicMessagesCountTokensID ||
		selected.ID() != evidence.ID() ||
		selected.Revision() != evidence.Revision() ||
		selected.ClientDialect() != plan.CodecPlan().ClientDialect() ||
		selected.Kind() != protocolspec.ClientOperationAuxiliary ||
		selected.PathMatch() != protocolspec.ClientOperationPathExact ||
		selected.Transport() != protocolspec.ClientOperationTransportHTTP ||
		selected.BodyKind() != protocolspec.ClientOperationBodyJSON ||
		selected.PathPattern() != evidence.Path() ||
		!slices.Contains(selected.Methods(), evidence.Method()) ||
		!selected.AllowsRawQuery(evidence.RawQuery()) {
		return errors.New("token-count operation evidence does not match the frozen Environment plan")
	}
	expectedReplay, err := exchangeReplayClass(selected.ReplayClass())
	if err != nil || replayClass != expectedReplay {
		return errors.New("token-count replay class does not match the frozen Environment plan")
	}
	return nil
}

// tokenCountCredential names the credential a request on the route would be
// encoded for, without leasing it, so replayed reasoning bound to the route
// is counted exactly when it would be replayed. A fixed account is known
// from the plan. An account selector is not run for a count; like a dry run
// that resolves no account (design 4.3), the count then binds to no account
// and leaves out reasoning a selected account would replay.
func (selection frozenSelection) tokenCountCredential() (providerauth.CredentialMode, string, error) {
	policy := selection.accountPolicy
	switch policy.Mode() {
	case environment.AccountSelectionOriginal:
		return providerauth.CredentialClientPassthrough, "", nil
	case environment.AccountSelectionFixed:
		account, available := policy.FixedAccount()
		if !available {
			return "", "", errors.New("fixed account is missing from the frozen route")
		}
		candidate, err := selection.managedCredentialCandidate(account)
		if err != nil {
			return "", "", err
		}
		return candidate.mode, candidate.account.ID, nil
	case environment.AccountSelectionJavaScript:
		return providerauth.CredentialManaged, "", nil
	default:
		return "", "", errors.New("account selection mode is invalid")
	}
}
