import 'package:vibermate_app/features/workbench/built_in_script_templates.g.dart';

typedef TransformSourceContract = ({String request, String response});

const structuredOutputGuard = r'''const payload = JSON.parse(request.body);
const formats = [
  payload.text && payload.text.format,
  payload.response_format,
  payload.output_config && payload.output_config.format,
  payload.output_format,
];
context.vibermateStructuredOutput = formats.some(function (format) {
  return format != null && format.type !== "text";
});''';

final transformSourceContracts = <String, Map<String, TransformSourceContract>>{
  for (final starter in _unguardedTransformSourceContracts.entries)
    starter.key: {
      for (final protocol in starter.value.entries)
        protocol.key: const {'turnTime', 'responseModel'}.contains(starter.key)
            ? (
                request: structuredOutputGuard,
                response:
                    'if (context.vibermateStructuredOutput === false) {\n${protocol.value.response}\n}',
              )
            : protocol.value,
    },
};

const localIdentityContract = (
  request: builtInHideLocalIdentityRequest,
  response: builtInHideLocalIdentityResponse,
);

const clientMetadataContract = (
  request: builtInHideClientMetadataRequest,
  response: '',
);

const agentIdsContract = (request: builtInHideAgentIdsRequest, response: '');

const blockSecretsContract = (
  request: r'''const privateKey = /-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----/;
const commonKey = /\b(?:sk-ant-[A-Za-z0-9_-]{16,}|sk-proj-[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{20,}|github_pat_[A-Za-z0-9_]{16,}|gh[pousr]_[A-Za-z0-9]{16,}|xox[baprs]-[A-Za-z0-9-]{16,}|AKIA[A-Z0-9]{16})\b/;
if (privateKey.test(request.body)) {
  runtime.block("private-key");
}
if (commonKey.test(request.body)) {
  runtime.block("secret-detected");
}''',
  response: '',
);

const privateContactsContract = (
  request: r'''context.redactions = [];
function hide(value, kind) {
  const existing = context.redactions.find(function (item) { return item[0] === value; });
  if (existing) return existing[1];
  const suffix = context.redactions.length + 1;
  const visible = kind === "email"
    ? "redacted-email-" + suffix + "@example.invalid"
    : "192.0.2." + suffix;
  context.redactions.push([value, visible]);
  return visible;
}
request.body = request.body.replace(
  /[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi,
  function (value) { return hide(value, "email"); }
);
request.body = request.body.replace(/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, function (value) {
  const parts = value.split(".").map(Number);
  const privateAddress = parts.every(function (part) { return part >= 0 && part <= 255; }) &&
    (parts[0] === 10 || parts[0] === 127 ||
      (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31) ||
      (parts[0] === 192 && parts[1] === 168));
  return privateAddress ? hide(value, "ip") : value;
});''',
  response: restoreRedactionsResponse,
);

const restoreRedactionsResponse = r'''if (Array.isArray(context.redactions)) {
  for (let index = 0; index < context.redactions.length; index += 1) {
    response.body = response.body
      .split(context.redactions[index][1])
      .join(context.redactions[index][0]);
  }
}''';

const _unguardedTransformSourceContracts =
    <String, Map<String, TransformSourceContract>>{
      'localIdentity': {
        'anthropic_messages': localIdentityContract,
        'openai_responses': localIdentityContract,
        'openai_chat': localIdentityContract,
      },
      'clientMetadata': {
        'anthropic_messages': clientMetadataContract,
        'openai_responses': clientMetadataContract,
        'openai_chat': clientMetadataContract,
      },
      'agentIds': {
        'anthropic_messages': agentIdsContract,
        'openai_responses': agentIdsContract,
        'openai_chat': agentIdsContract,
      },
      'blockSecrets': {
        'anthropic_messages': blockSecretsContract,
        'openai_responses': blockSecretsContract,
        'openai_chat': blockSecretsContract,
      },
      'privateContacts': {
        'anthropic_messages': privateContactsContract,
        'openai_responses': privateContactsContract,
        'openai_chat': privateContactsContract,
      },
      'turnTime': {
        'anthropic_messages': _turnTimeUnifiedContract,
        'openai_responses': _turnTimeUnifiedContract,
        'openai_chat': _turnTimeUnifiedContract,
      },
      'replyLanguage': {
        'anthropic_messages': _replyLanguageUnifiedContract,
        'openai_responses': _replyLanguageUnifiedContract,
        'openai_chat': _replyLanguageUnifiedContract,
      },
      'workspaceRules': {
        'anthropic_messages': _workspaceRulesUnifiedContract,
        'openai_responses': _workspaceRulesUnifiedContract,
        'openai_chat': _workspaceRulesUnifiedContract,
      },
      'responseModel': {
        'anthropic_messages': _responseModelUnifiedContract,
        'openai_responses': _responseModelUnifiedContract,
        'openai_chat': _responseModelUnifiedContract,
      },
    };

const _turnTimeUnifiedContract = (
  request: '',
  response: r'''const payload = JSON.parse(response.body);
const label = runtime.turn.startedAt + (runtime.device.timeZone ? " · " + runtime.device.timeZone : "");
const note = runtime.annotations.create("turn-time", label);
if (response.streaming) {
  if (!context.turnTimeShown) {
    if (payload.type === "response.output_text.delta" && typeof payload.delta === "string") {
      payload.delta = note + "\n" + payload.delta;
      context.turnTimeShown = true;
    } else if (payload.type === "content_block_delta" && payload.delta && payload.delta.type === "text_delta" && typeof payload.delta.text === "string") {
      payload.delta.text = note + "\n" + payload.delta.text;
      context.turnTimeShown = true;
    } else if (Array.isArray(payload.choices) && payload.choices[0] && payload.choices[0].delta && typeof payload.choices[0].delta.content === "string") {
      payload.choices[0].delta.content = note + "\n" + payload.choices[0].delta.content;
      context.turnTimeShown = true;
    }
  }
} else if (Array.isArray(payload.output)) {
  for (let i = 0; i < payload.output.length; i += 1) {
    const item = payload.output[i];
    if (!Array.isArray(item.content)) continue;
    for (let j = 0; j < item.content.length; j += 1) {
      if (item.content[j].type === "output_text" && typeof item.content[j].text === "string") {
        item.content[j].text = note + "\n" + item.content[j].text;
        i = payload.output.length;
        break;
      }
    }
  }
} else if (Array.isArray(payload.content)) {
  payload.content.unshift({ type: "text", text: note });
} else if (Array.isArray(payload.choices) && payload.choices[0] && payload.choices[0].message && typeof payload.choices[0].message.content === "string") {
  payload.choices[0].message.content = note + "\n" + payload.choices[0].message.content;
}
response.body = JSON.stringify(payload);''',
);

const _replyLanguageUnifiedContract = (
  request: r'''const payload = JSON.parse(request.body);
const guidance = "Reply in Simplified Chinese unless the user explicitly requests another language.";
if ("input" in payload || "instructions" in payload) {
  payload.instructions = typeof payload.instructions === "string"
    ? payload.instructions + "\n\n" + guidance
    : guidance;
} else if ("system" in payload || request.path.indexOf("/messages") !== -1) {
  if (typeof payload.system === "string") {
    payload.system += "\n\n" + guidance;
  } else if (Array.isArray(payload.system)) {
    payload.system.push({ type: "text", text: guidance });
  } else {
    payload.system = guidance;
  }
} else {
  if (!Array.isArray(payload.messages)) payload.messages = [];
  let message;
  for (let i = 0; i < payload.messages.length; i += 1) {
    if (payload.messages[i].role === "developer" || payload.messages[i].role === "system") {
      message = payload.messages[i];
      break;
    }
  }
  if (message && typeof message.content === "string") {
    message.content += "\n\n" + guidance;
  } else {
    payload.messages.unshift({ role: "developer", content: guidance });
  }
}
request.body = JSON.stringify(payload);''',
  response: '',
);

const _workspaceRulesUnifiedContract = (
  request: r'''const payload = JSON.parse(request.body);
const rules = {
  "example": "Treat workspace details as confidential and do not repeat secrets.",
  "work": "Treat workspace details as confidential and do not repeat secrets.",
  "personal": "Prefer concise answers and explain destructive steps before running them.",
};
const guidance = rules[runtime.workspace.label];
if (guidance) {
  if ("input" in payload || "instructions" in payload) {
    payload.instructions = typeof payload.instructions === "string"
      ? payload.instructions + "\n\n" + guidance
      : guidance;
  } else if ("system" in payload || request.path.indexOf("/messages") !== -1) {
    if (typeof payload.system === "string") {
      payload.system += "\n\n" + guidance;
    } else if (Array.isArray(payload.system)) {
      payload.system.push({ type: "text", text: guidance });
    } else {
      payload.system = guidance;
    }
  } else {
    if (!Array.isArray(payload.messages)) payload.messages = [];
    let message;
    for (let i = 0; i < payload.messages.length; i += 1) {
      if (payload.messages[i].role === "developer" || payload.messages[i].role === "system") {
        message = payload.messages[i];
        break;
      }
    }
    if (message && typeof message.content === "string") {
      message.content += "\n\n" + guidance;
    } else {
      payload.messages.unshift({ role: "developer", content: guidance });
    }
  }
  request.body = JSON.stringify(payload);
}''',
  response: '',
);

const _responseModelUnifiedContract = (
  request: '',
  response: r'''const payload = JSON.parse(response.body);
if (payload.type === "message_start" && payload.message && typeof payload.message.model === "string") {
  context.responseModel = payload.message.model;
}
if (payload.response && typeof payload.response.model === "string") {
  context.responseModel = payload.response.model;
}
if (typeof payload.model === "string") {
  context.responseModel = payload.model;
}
if (context.responseModel) {
  const note = runtime.annotations.create("response-model", context.responseModel);
  if (response.streaming) {
    if (!context.responseModelShown) {
      if (payload.type === "response.output_text.delta" && typeof payload.delta === "string") {
        payload.delta = note + "\n" + payload.delta;
        context.responseModelShown = true;
      } else if (payload.type === "content_block_delta" && payload.delta && payload.delta.type === "text_delta" && typeof payload.delta.text === "string") {
        payload.delta.text = note + "\n" + payload.delta.text;
        context.responseModelShown = true;
      } else if (Array.isArray(payload.choices) && payload.choices[0] && payload.choices[0].delta && typeof payload.choices[0].delta.content === "string") {
        payload.choices[0].delta.content = note + "\n" + payload.choices[0].delta.content;
        context.responseModelShown = true;
      }
    }
  } else if (Array.isArray(payload.output)) {
    for (let i = 0; i < payload.output.length; i += 1) {
      const item = payload.output[i];
      if (!Array.isArray(item.content)) continue;
      for (let j = 0; j < item.content.length; j += 1) {
        if (item.content[j].type === "output_text" && typeof item.content[j].text === "string") {
          item.content[j].text = note + "\n" + item.content[j].text;
          i = payload.output.length;
          break;
        }
      }
    }
  } else if (Array.isArray(payload.content)) {
    payload.content.unshift({ type: "text", text: note });
  } else if (Array.isArray(payload.choices) && payload.choices[0] && payload.choices[0].message && typeof payload.choices[0].message.content === "string") {
    payload.choices[0].message.content = note + "\n" + payload.choices[0].message.content;
  }
}
response.body = JSON.stringify(payload);''',
);

const accountSelectorSourceContracts = <String, String>{
  'loginUser': r'''const accountByLogin = {
  "alice": "account.team-a",
  "bob": "account.team-b",
};
if (!runtime.login.username) {
  throw new Error("ViberMate login is required");
}
const accountId = accountByLogin[runtime.login.username];
if (!accounts.some(function (account) { return account.id === accountId; })) {
  throw new Error("No Account is configured for this ViberMate login");
}
selection.accountId = accountId;''',
};
