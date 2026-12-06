import '../../core/api/control_models.dart';
import '../../core/design/agent_identity.dart';
import '../../core/i18n/app_copy.dart';
import '../../core/i18n/time_format.dart';
import 'workbench_controller.dart';

/// Shared conversation title helper used by both Sessions and Scripts'
/// real-record test picker so both screens name conversations identically.
String captureConversationTitle(
  AppCopy copy,
  ConversationSummary conversation,
  int index,
) {
  final displayName = conversation.conversation.displayName?.trim();
  final identity = conversation.conversation.clientIdentity;
  final actorLabel = identity?.actorLabel?.trim();
  final actorId = identity?.actorId?.trim();
  return switch (conversation.conversation.kind) {
    'main' => copy('capture.conversation_main'),
    'agent'
        when identity?.actorIsSubagent == true &&
            actorLabel != null &&
            actorLabel.isNotEmpty =>
      copy.format('capture.showing.subagent', {'name': actorLabel}),
    'agent' when actorLabel != null && actorLabel.isNotEmpty => actorLabel,
    'agent'
        when displayName != null &&
            displayName.isNotEmpty &&
            displayName != actorId =>
      displayName,
    'agent'
        when identity?.actorIsSubagent == true &&
            actorId != null &&
            actorId.isNotEmpty =>
      'subagent · ${_compactIdentity(actorId)}',
    'agent' when actorId != null && actorId.isNotEmpty =>
      '${identity?.client ?? 'agent'} · ${_compactIdentity(actorId)}',
    'isolated_subagent' => copy.format('capture.conversation_subagent', {
      'time': TimeFormat(copy).compact(conversation.firstObservedAt),
    }),
    'pending_exchange' => copy.format('capture.conversation_pending', {
      'time': TimeFormat(
        copy,
      ).compact(conversation.firstObservedAt, seconds: true),
    }),
    'isolated_exchange' => copy.format('capture.conversation_exchange', {
      'time': TimeFormat(
        copy,
      ).compact(conversation.firstObservedAt, seconds: true),
    }),
    _ when displayName != null && displayName.isNotEmpty => displayName,
    _ => copy.format('capture.conversation_numbered', {'number': index + 1}),
  };
}

/// Returns the human-friendly agent label for a capture session.
String captureAgentDisplayName(CaptureRecord capture, AppCopy copy) {
  final managed = capture.managedRun;
  if (managed != null) {
    final identity = AgentIdentity.resolve([
      managed.executableLabel,
      managed.canonicalExecutablePath,
    ]);
    if (identity != null) return identity.label;
    if (managed.executableLabel.trim().isNotEmpty) {
      return managed.executableLabel.trim();
    }
  }
  final identity = AgentIdentity.resolve([capture.displayName]);
  if (identity != null) return identity.label;
  if (capture.displayName.trim().isNotEmpty) {
    return capture.displayName.trim();
  }
  return copy('capture.manual');
}

/// Returns the short workspace/project label for a capture session, if any.
String? captureWorkspaceDisplayName(CaptureRecord capture) {
  final workspace = capture.managedRun?.workspaceLabel?.trim();
  if (workspace != null && workspace.isNotEmpty) return workspace;
  final cwd = capture.managedRun?.cwd.trim();
  if (cwd != null && cwd.isNotEmpty) {
    final parts = cwd.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty);
    if (parts.isNotEmpty) return parts.last;
  }
  return null;
}

/// Formats a session item for Scripts' real-record picker:
/// `{agent} · {project} · running · started {time}` or
/// `{agent} · {project} · ended {time}`.
String formatSessionPickerLabel(CaptureRecord capture, AppCopy copy) {
  final agent = captureAgentDisplayName(capture, copy);
  final project = captureWorkspaceDisplayName(capture);
  final formatter = TimeFormat(copy);
  final running = capture.running;
  final timeText = running
      ? TimeFormat.clock(capture.createdAt)
      : formatter.compact(capture.updatedAt);
  if (project != null) {
    return copy.format(
      running
          ? 'code_library.sample.session.running'
          : 'code_library.sample.session.ended',
      {'agent': agent, 'project': project, 'time': timeText},
    );
  }
  return copy.format(
    running
        ? 'code_library.sample.session.running_no_project'
        : 'code_library.sample.session.ended_no_project',
    {'agent': agent, 'time': timeText},
  );
}

/// Formats the short captured-sample source description:
/// `From a real request · Claude Code · vibermate · 17:42`.
String formatCapturedSampleSource(
  CaptureRecord? capture,
  DateTime occurredAt,
  AppCopy copy,
) {
  final timeText = TimeFormat.clock(occurredAt);
  if (capture == null) {
    return copy.format('environment.transform.sample.source.captured', {
      'source': copy('capture.manual'),
      'time': timeText,
    });
  }
  final agent = captureAgentDisplayName(capture, copy);
  final project = captureWorkspaceDisplayName(capture);
  final source = project != null ? '$agent · $project' : agent;
  return copy.format('environment.transform.sample.source.captured', {
    'source': source,
    'time': timeText,
  });
}

String _compactIdentity(String value) {
  if (value.length <= 16) return value;
  return '${value.substring(0, 6)}…${value.substring(value.length - 8)}';
}
